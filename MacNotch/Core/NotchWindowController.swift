// NotchWindowController.swift
// Manages the transparent Dynamic Island window.
// Uses level NSWindow.Level.screenSaver so it floats above standard content and menu bar.

import AppKit
import SwiftUI
import Combine

final class NotchWindowController: NSWindowController {

    private var outsideClickMonitor: Any?
    private var keyboardMonitor: Any?
    /// App that was frontmost before a keyboard open took focus; gets it back on close.
    private var appToRestoreOnCollapse: NSRunningApplication?
    private var geometrySyncWorkItem: DispatchWorkItem?
    private var expandedLayoutCancellable: AnyCancellable?
    private var isFrameAnimationRunning = false
    private var pendingFrame: NSRect?
    private var pendingFrameDuration: Double?

    // MARK: - Init
    init() {
        let screen = NotchDetector.targetScreen()
        let collapsed = Self.collapsedFrame(screen: screen)

        let window = NotchWindow(
            contentRect: collapsed,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.level = .screenSaver
        // This panel is a system-style overlay. It must follow the user across
        // Spaces, Stage Manager groups, and full-screen app Spaces instead of
        // behaving like a stationary desktop window.
        window.collectionBehavior = [
            .canJoinAllSpaces,
            .canJoinAllApplications,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = !NotchDetector.hasPhysicalNotch()
        window.ignoresMouseEvents = false
        window.acceptsMouseMovedEvents = true

        super.init(window: window)

        let contentView = NotchView()
            .environmentObject(AppState.shared)
        // Keep the host below a plain AppKit content view. SwiftUI must not
        // negotiate or animate this window's size; the window controller owns it.
        window.contentView = WindowContentHost.container(
            for: contentView,
            size: collapsed.size,
            clipToNotchShape: true
        )

        expandedLayoutCancellable = AppState.shared.$activeTab
            .combineLatest(AppState.shared.$expandedHeight)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.resizeExpandedWindowForCurrentContent()
            }

        // Listen for screen changes to keep centered
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        // Dismiss when clicking anywhere outside the panel
        setupOutsideClickMonitor()
        setupKeyboardNavigation()
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        geometrySyncWorkItem?.cancel()
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = keyboardMonitor {
            NSEvent.removeMonitor(monitor)
        }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Expand / Collapse
    /// - Parameter focus: true when opened from the keyboard (hotkey, double-Shift,
    ///   menu). The panel then takes keyboard focus so it can be used without a
    ///   mouse. Hover opens never take focus, so typing elsewhere isn't interrupted.
    func expand(focus: Bool = false) {
        if focus { takeKeyboardFocus() }
        guard window != nil, !AppState.shared.isExpanded else { return }
        let screen = NotchDetector.targetScreen()
        let appState = AppState.shared
        let expanded = Self.expandedFrame(width: appState.expandedWidth,
                                          height: Self.expandedHeight(for: appState),
                                          screen: screen)
        appState.isExpanded = true
        animateFrame(to: expanded, duration: AnimationConstants.notchExpandDuration)
    }

    func collapse() {
        guard window != nil, AppState.shared.isExpanded, AppState.previewTab == nil else { return }
        let screen = NotchDetector.targetScreen()
        let collapsed = Self.collapsedFrame(screen: screen)
        AppState.shared.isExpanded = false
        animateFrame(to: collapsed, duration: AnimationConstants.collapseDuration)
        returnKeyboardFocus()
    }

    // MARK: - Keyboard focus & navigation
    private func takeKeyboardFocus() {
        guard let window else { return }
        if !NSApp.isActive {
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                appToRestoreOnCollapse = frontmost
            }
            NSApp.activate(ignoringOtherApps: true)
        }
        window.makeKeyAndOrderFront(nil)
    }

    private func returnKeyboardFocus() {
        guard let previousApp = appToRestoreOnCollapse else { return }
        appToRestoreOnCollapse = nil
        // If the user already clicked into another app, leave focus where they put it.
        guard NSApp.isActive, !previousApp.isTerminated else { return }
        previousApp.activate()
    }

    private func setupKeyboardNavigation() {
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  AppState.shared.isExpanded else { return event }
            return MainActor.assumeIsolated { self.handleKey(event, in: window) } ? nil : event
        }
    }

    /// Returns true when the key was handled.
    @MainActor
    private func handleKey(_ event: NSEvent, in window: NSWindow) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.numericPad, .function, .capsLock])
        // Leave text fields, the command palette and shortcuts with modifiers alone.
        let isEditingText = window.firstResponder is NSText
        let paletteOpen = CommandPaletteService.shared.isVisible
        let appState = AppState.shared

        switch event.keyCode {
        case 53: // Esc
            guard !paletteOpen else { return false }
            if isEditingText { window.makeFirstResponder(nil); return true }
            collapse()
            return true
        case 123, 124: // ← →
            guard modifiers.isEmpty, !isEditingText, !paletteOpen else { return false }
            let tabs = appState.visibleTabs
            guard !tabs.isEmpty else { return false }
            let current = tabs.firstIndex(of: appState.activeTab) ?? 0
            let next = event.keyCode == 124
                ? (current + 1) % tabs.count
                : (current - 1 + tabs.count) % tabs.count
            appState.activeTab = tabs[next]
            NSAccessibility.post(
                element: window,
                notification: .announcementRequested,
                userInfo: [.announcement: "\(tabs[next].title) tab", .priority: NSAccessibilityPriorityLevel.high.rawValue]
            )
            return true
        case 49: // Space
            // With Full Keyboard Access on, Space presses the focused control instead.
            guard modifiers.isEmpty, !isEditingText, !paletteOpen,
                  !NSApp.isFullKeyboardAccessEnabled, appState.activeTab == .music else { return false }
            MediaRemoteService.shared.togglePlayPause()
            return true
        default:
            return false
        }
    }

    // MARK: - Outside Click Dismissal
    private func setupOutsideClickMonitor() {
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard AppState.shared.isExpanded else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, AppState.shared.isExpanded,
                      let currentWindow = self.window,
                      !currentWindow.frame.contains(NSEvent.mouseLocation) else { return }
                self.collapse()
            }
        }
    }

    // MARK: - Screen change
    @objc private func screenChanged() {
        geometrySyncWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.resynchronizeGeometry()
        }
        geometrySyncWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }

    func resynchronizeGeometry() {
        geometrySyncWorkItem?.cancel()
        geometrySyncWorkItem = nil
        let screen = NotchDetector.targetScreen()
        let hasNotch = NotchDetector.hasPhysicalNotch(on: screen)
        AppState.shared.hasPhysicalNotch = hasNotch
        window?.hasShadow = !hasNotch
        let frame = AppState.shared.isExpanded
            ? Self.expandedFrame(width: AppState.shared.expandedWidth,
                                 height: Self.expandedHeight(for: AppState.shared),
                                 screen: screen)
            : Self.collapsedFrame(screen: screen)
        if isFrameAnimationRunning {
            // Let the in-flight AppKit animation finish, then apply this newer
            // display/sleep geometry as an immediate correction.
            pendingFrame = frame
            pendingFrameDuration = 0
        } else {
            window?.setFrame(frame, display: true)
        }
        if window?.isVisible == false {
            window?.orderFrontRegardless()
        }
    }

    // MARK: - Frame helpers
    private static func collapsedFrame(screen: NSScreen) -> NSRect {
        NotchDetector.collapsedFrame(screen: screen)
    }

    private static func expandedFrame(width: CGFloat, height: CGFloat, screen: NSScreen) -> NSRect {
        NotchDetector.expandedFrame(width: width, height: height, screen: screen)
    }

    private static func expandedHeight(for appState: AppState) -> CGFloat {
        // The launcher grid needs extra room; every other tab fits the standard height.
        let launcherMinimumHeight: CGFloat = 600
        switch appState.activeTab {
        case .launcher:
            return max(appState.expandedHeight, launcherMinimumHeight)
        default:
            return appState.expandedHeight
        }
    }

    private func resizeExpandedWindowForCurrentContent() {
        guard AppState.shared.isExpanded else { return }
        let appState = AppState.shared
        let screen = NotchDetector.targetScreen()
        let frame = Self.expandedFrame(
            width: appState.expandedWidth,
            height: Self.expandedHeight(for: appState),
            screen: screen
        )
        animateFrame(to: frame, duration: AnimationConstants.notchExpandDuration)
    }

    private func animateFrame(to frame: NSRect, duration: Double) {
        guard let window else { return }
        guard !isFrameAnimationRunning else {
            // Coalesce rapid hover/click requests. Starting another NSWindow
            // animator before the previous one completes can leave its stale
            // completion handler fighting the new frame.
            pendingFrame = frame
            pendingFrameDuration = duration
            return
        }
        guard !window.frame.equalTo(frame) else { return }

        isFrameAnimationRunning = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self, weak window] in
            guard let self, let window else { return }
            window.setFrame(frame, display: true)
            self.isFrameAnimationRunning = false

            guard let nextFrame = self.pendingFrame else { return }
            let nextDuration = self.pendingFrameDuration ?? 0
            self.pendingFrame = nil
            self.pendingFrameDuration = nil
            guard !window.frame.equalTo(nextFrame) else { return }

            if nextDuration > 0 {
                self.animateFrame(to: nextFrame, duration: nextDuration)
            } else {
                window.setFrame(nextFrame, display: true)
            }
        })
    }
}

// MARK: - NotchWindow (NSPanel subclass)
final class NotchWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Passive visual layer for compact now playing. It passes mouse events to the app below.
final class NowPlayingOverlayWindowController: NSWindowController {
    private var stateCancellable: AnyCancellable?
    private var peekCancellable: AnyCancellable?
    private var peekGeneration = 0
    private var showingIntro = false
    private var visibilityGeneration = 0
    private var geometrySyncWorkItem: DispatchWorkItem?

    init() {
        let screen = NotchDetector.targetScreen()
        let frame = Self.activityFrame(screen: screen)
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .screenSaver
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .canJoinAllApplications,
            .ignoresCycle,
            .fullScreenAuxiliary
        ]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true

        super.init(window: panel)
        let activityView = NowPlayingActivityView().environmentObject(AppState.shared)
        panel.contentView = WindowContentHost.container(for: activityView, size: frame.size)

        let timerActive = AppState.shared.$currentTimerState
            .map { state -> Bool in
                switch state {
                case .countdown, .pomodoro: return true
                default: return false
                }
            }
        stateCancellable = Publishers.CombineLatest4(
            MediaRemoteService.shared.$trackTitle,
            MediaRemoteService.shared.$isPlaying,
            AppState.shared.$isExpanded,
            AppState.shared.$isShowingStartupIntro
        )
        .combineLatest(CallActivityService.shared.$isCallActive, timerActive, FullScreenMonitor.shared.$isFrontAppFullScreen)
        .removeDuplicates {
            $0.0.0 == $1.0.0 && $0.0.1 == $1.0.1 && $0.0.2 == $1.0.2 &&
                $0.0.3 == $1.0.3 && $0.1 == $1.1 && $0.2 == $1.2 && $0.3 == $1.3
        }
        .sink { [weak self] activityState, isCallActive, isTimerActive, isFullScreen in
            guard let self else { return }
            let (trackTitle, isPlaying, isExpanded, isShowingIntro) = activityState
            let musicPlaying = trackTitle != nil && isPlaying
            if isShowingIntro {
                self.showIntro()
            } else if isFullScreen && !AppState.shared.hasPhysicalNotch {
                // Without a notch there is no spare strip; keep full-screen content clear.
                self.endPeek(animated: false)
                self.hideActivity()
            } else if (isCallActive || musicPlaying || isTimerActive) && !isExpanded {
                let wasHidden = self.window?.isVisible != true || (self.window?.alphaValue ?? 0) < 0.99
                if isFullScreen { self.endPeek(animated: false) }
                PillPresentation.shared.isSlim = isFullScreen
                self.showActivity()
                // Music just started while the notch is closed: introduce the song.
                if wasHidden && musicPlaying && !isCallActive && !isFullScreen { self.peek() }
            } else {
                self.endPeek(animated: false)
                self.hideActivity()
            }
        }

        // The front app's menus change with the active app; re-fit the wings.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.window, panel.isVisible, !self.showingIntro else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, self.window?.isVisible == true, !self.showingIntro else { return }
                    self.fitWingsToMenuBar(screen: NotchDetector.targetScreen())
                }
            }
        }

        // A new song while the notch is closed drops the pill down to show it.
        peekCancellable = MediaRemoteService.shared.$trackGeneration
            .dropFirst()
            .removeDuplicates()
            .debounce(for: .milliseconds(350), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                let media = MediaRemoteService.shared
                guard let self, media.trackTitle != nil, media.isPlaying,
                      !FullScreenMonitor.shared.isFrontAppFullScreen,
                      !AppState.shared.isExpanded, !AppState.shared.isShowingStartupIntro,
                      !CallActivityService.shared.isCallActive,
                      self.window?.isVisible == true else { return }
                self.peek()
            }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        geometrySyncWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    private func peek() {
        guard let panel = window, !AccessibilitySettings.shared.reduceMotionPreferred,
              !PillPresentation.shared.isSlim else { return }
        peekGeneration += 1
        let generation = peekGeneration
        PillPresentation.shared.isPeeking = true
        let frame = Self.activityFrame(screen: NotchDetector.targetScreen(), peeking: true)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.32
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1.0)
            panel.animator().setFrame(frame, display: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            guard let self, self.peekGeneration == generation else { return }
            self.endPeek(animated: true)
        }
    }

    private func endPeek(animated: Bool) {
        guard PillPresentation.shared.isPeeking else { return }
        peekGeneration += 1
        PillPresentation.shared.isPeeking = false
        guard let panel = window, !showingIntro else { return }
        let frame = Self.activityFrame(screen: NotchDetector.targetScreen(), slim: PillPresentation.shared.isSlim)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.3
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

    /// Re-measures the free menu-bar space beside the notch and sizes the wings.
    /// Measuring talks to other apps over Accessibility, so it runs off the main
    /// thread; the pill is resized when the answer arrives.
    private func fitWingsToMenuBar(screen: NSScreen) {
        guard NotchDetector.hasPhysicalNotch(on: screen) else { return }
        let geometry = MenuBarSpace.NotchGeometry(screen: screen)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let space = MenuBarSpace.freeSpace(around: geometry)
            DispatchQueue.main.async {
                guard let self else { return }
                let fit: (CGFloat) -> CGFloat = { gap in
                    min(PillMetrics.wingWidth,
                        max(PillMetrics.minimumWingWidth, gap - PillMetrics.wingClearance - NotchMetrics.collapsedShoulder))
                }
                let pill = PillPresentation.shared
                // Right side: the spacer status item moves icons aside, so keep it full.
                let left = fit(space.left), right = PillMetrics.wingWidth
                guard pill.leftWing != left || pill.rightWing != right else { return }
                pill.leftWing = left
                pill.rightWing = right
                guard let panel = self.window, panel.isVisible, !self.showingIntro else { return }
                panel.setFrame(
                    Self.activityFrame(
                        screen: NotchDetector.targetScreen(),
                        peeking: pill.isPeeking,
                        slim: pill.isSlim
                    ),
                    display: true
                )
            }
        }
    }

    private func showActivity() {
        guard let panel = window else { return }
        let screen = NotchDetector.targetScreen()
        if NotchDetector.hasPhysicalNotch(on: screen) {
            MenuBarSpacer.shared.reserve(
                width: PillMetrics.wingWidth + NotchMetrics.collapsedShoulder + PillMetrics.wingClearance
            )
        }
        fitWingsToMenuBar(screen: screen)
        let frame = Self.activityFrame(
            screen: screen,
            peeking: PillPresentation.shared.isPeeking,
            slim: PillPresentation.shared.isSlim
        )
        let shouldAnimate = !panel.isVisible || showingIntro || panel.alphaValue < 0.99
        visibilityGeneration += 1
        showingIntro = false
        panel.setFrame(frame, display: true)
        panel.alphaValue = shouldAnimate ? 0 : 1
        panel.orderFrontRegardless()
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    private func showIntro() {
        guard let panel = window else { return }
        let shouldAnimate = !panel.isVisible || !showingIntro || panel.alphaValue < 0.99
        visibilityGeneration += 1
        showingIntro = true
        panel.setFrame(Self.introFrame(screen: NotchDetector.targetScreen()), display: true)
        panel.alphaValue = shouldAnimate ? 0 : 1
        panel.orderFrontRegardless()
        if shouldAnimate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.4
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    @objc private func screenChanged() {
        geometrySyncWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.resynchronizeGeometry()
        }
        geometrySyncWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }

    func resynchronizeGeometry() {
        geometrySyncWorkItem?.cancel()
        geometrySyncWorkItem = nil
        guard let panel = window else { return }
        let screen = NotchDetector.targetScreen()
        PillPresentation.shared.isSlim = FullScreenMonitor.shared.isFrontAppFullScreen
        let frame = showingIntro
            ? Self.introFrame(screen: screen)
            : Self.activityFrame(screen: screen, slim: PillPresentation.shared.isSlim)
        panel.setFrame(frame, display: true)
        if AppState.shared.isShowingStartupIntro {
            showIntro()
        } else if !(FullScreenMonitor.shared.isFrontAppFullScreen && !AppState.shared.hasPhysicalNotch),
                  !AppState.shared.isExpanded,
                  CallActivityService.shared.isCallActive
                    || (MediaRemoteService.shared.trackTitle != nil && MediaRemoteService.shared.isPlaying)
                    || AppState.shared.hasActiveCountdown {
            showActivity()
        } else {
            hideActivity()
        }
    }

    private func hideActivity() {
        MenuBarSpacer.shared.release()
        showingIntro = false
        guard let panel = window, panel.isVisible else { return }
        visibilityGeneration += 1
        let generation = visibilityGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.42
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self,
                      self.visibilityGeneration == generation,
                      !AppState.shared.isShowingStartupIntro else { return }
                let hasVisibleActivity = !AppState.shared.isExpanded &&
                    (CallActivityService.shared.isCallActive ||
                     (MediaRemoteService.shared.trackTitle != nil && MediaRemoteService.shared.isPlaying))
                guard !hasVisibleActivity else { return }
                panel.orderOut(nil)
            }
        }
    }

    private static func activityFrame(screen: NSScreen, peeking: Bool = false, slim: Bool = false) -> NSRect {
        let hasNotch = NotchDetector.hasPhysicalNotch(on: screen)
        let notchWidth = NotchDetector.notchWidth(on: screen)
        let shoulder = NotchMetrics.collapsedShoulder
        let rowHeight = hasNotch ? NotchDetector.notchHeight(on: screen) : PillMetrics.rowHeightWithoutNotch
        // Slim (full screen): no strip below the notch row, so nothing reaches the content.
        var height = slim ? rowHeight : rowHeight + PillMetrics.stripHeight
        // The peek keeps the pill's width so it never covers more of the menu bar.
        if peeking && !slim { height += PillMetrics.peekHeight }
        let y = screen.frame.maxY - height - (hasNotch ? 0 : 4)

        if hasNotch {
            // Wings sized to the free menu-bar space on each side.
            let pill = PillPresentation.shared
            let notchMinX = NotchDetector.centerX(on: screen) - notchWidth / 2
            let x = notchMinX - shoulder - pill.leftWing
            let width = pill.leftWing + notchWidth + pill.rightWing + shoulder * 2
            return NSRect(x: round(x), y: round(y), width: round(width), height: height)
        }
        let width: CGFloat = 280
        let x = NotchDetector.centerX(on: screen) - width / 2
        return NSRect(x: round(x), y: round(y), width: width, height: height)
    }

    /// The intro grows out of the notch, so it hangs flush from the top of the screen.
    private static func introFrame(screen: NSScreen) -> NSRect {
        let topInset = NotchDetector.hasPhysicalNotch(on: screen) ? NotchDetector.notchHeight(on: screen) : 0
        let width = min(400, screen.frame.width - 24)
        let height = topInset + 92
        let x = NotchDetector.centerX(on: screen) - width / 2
        return NSRect(x: round(x), y: screen.frame.maxY - height, width: round(width), height: height)
    }

}

/// Clips the actual AppKit content surface to the same continuous corners as the notch.
private final class NotchContentMaskView: NSView {
    private var shapeCancellable: AnyCancellable?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        // Square top flush with the screen edge; only the bottom corners round.
        // (AppKit layers are not flipped, so the bottom edge is minY.)
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        setCornerRadius(
            expanded: AppState.shared.isExpanded,
            hasPhysicalNotch: AppState.shared.hasPhysicalNotch,
            animated: false
        )

        shapeCancellable = Publishers.CombineLatest(
            AppState.shared.$isExpanded,
            AppState.shared.$hasPhysicalNotch
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] expanded, hasPhysicalNotch in
            self?.setCornerRadius(
                expanded: expanded,
                hasPhysicalNotch: hasPhysicalNotch,
                animated: true
            )
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func setCornerRadius(expanded: Bool, hasPhysicalNotch: Bool, animated: Bool) {
        guard let layer else { return }
        let targetRadius: CGFloat = expanded
            ? NotchMetrics.expandedBottomRadius
            : NotchMetrics.collapsedBottomRadius
        let startRadius = layer.cornerRadius
        guard abs(startRadius - targetRadius) > 0.1 else { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = targetRadius
        CATransaction.commit()

        guard animated else { return }
        let animation = CABasicAnimation(keyPath: "cornerRadius")
        animation.fromValue = startRadius
        animation.toValue = targetRadius
        animation.duration = expanded ? AnimationConstants.notchExpandDuration : AnimationConstants.collapseDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "notchCornerRadius")
    }
}

/// Embeds SwiftUI in a fixed AppKit container so `NSHostingView` cannot resize
/// the window in response to changing SwiftUI ideal sizes during a display cycle.
enum WindowContentHost {
    static func container<Content: View>(
        for rootView: Content,
        size: CGSize,
        ignoringSafeArea: Bool = true,
        clipToNotchShape: Bool = false
    ) -> NSView {
        let frame = NSRect(origin: .zero, size: size)
        let container: NSView = clipToNotchShape
            ? NotchContentMaskView(frame: frame)
            : NSView(frame: frame)
        container.autoresizingMask = [.width, .height]

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.sizingOptions = []
        if ignoringSafeArea, #available(macOS 13.3, *) {
            hostingView.safeAreaRegions = []
        }
        hostingView.frame = container.bounds
        hostingView.autoresizingMask = [.width, .height]
        container.addSubview(hostingView)
        return container
    }
}

/// Tracks whether the frontmost app is in full screen (e.g. a full-screen video),
/// so the closed-notch pill can get out of the way.
@MainActor
final class FullScreenMonitor: ObservableObject {
    static let shared = FullScreenMonitor()

    @Published private(set) var isFrontAppFullScreen = false

    private var observers: [NSObjectProtocol] = []
    private var pendingCheck: DispatchWorkItem?
    private var recheckTimer: Timer?

    private init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { FullScreenMonitor.shared.scheduleCheck() }
            })
        }
        check()
        // While the pill has something to show, re-check now and then so a
        // wrong answer can't stick until the next app or Space switch.
        let timer = Timer(timeInterval: 4, repeats: true) { _ in
            MainActor.assumeIsolated {
                let media = MediaRemoteService.shared
                let busy = (media.trackTitle != nil && media.isPlaying)
                    || AppState.shared.hasActiveCountdown
                    || CallActivityService.shared.isCallActive
                if busy && !AppState.shared.isExpanded { FullScreenMonitor.shared.check() }
            }
        }
        timer.tolerance = 1.5
        RunLoop.main.add(timer, forMode: .common)
        recheckTimer = timer
    }

    /// Space switches animate; check once they have settled, and again shortly after.
    func scheduleCheck() {
        pendingCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.check()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.check() }
        }
        pendingCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func check() {
        // nil means Mac Notch itself is in front: keep the last answer.
        guard let fullScreen = Self.frontAppIsFullScreen() else { return }
        if fullScreen != isFrontAppFullScreen { isFrontAppFullScreen = fullScreen }
    }

    private static func frontAppIsFullScreen() -> Bool? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return false }
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }

        // Ask the app's focused window directly (needs Accessibility, which the
        // hotkeys already use).
        if AXIsProcessTrusted() {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            var window: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
               let window {
                var value: CFTypeRef?
                // swiftlint:disable:next force_cast
                if AXUIElementCopyAttributeValue(window as! AXUIElement, "AXFullScreen" as CFString, &value) == .success,
                   let isFullScreen = value as? Bool {
                    return isFullScreen
                }
            }
        }

        // Fallback: in a full-screen Space macOS takes the menu bar off screen,
        // and the app's window spans the full width. A maximised window keeps
        // the menu bar, so it isn't mistaken for full screen.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let menuBarLevel = Int(CGWindowLevelForKey(.mainMenuWindow))
        var menuBarOnScreen = false
        var hasFullWidthWindow = false
        for info in windows {
            guard let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let y = bounds["Y"] ?? 0
            let width = bounds["Width"] ?? 0
            let height = bounds["Height"] ?? 0
            let layer = info[kCGWindowLayer as String] as? Int
            if layer == menuBarLevel && y >= 0 && height > 0 && abs(width - screen.frame.width) < 2 {
                menuBarOnScreen = true
            }
            if layer == 0,
               (info[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier,
               abs(width - screen.frame.width) < 2,
               height >= screen.frame.height - screen.safeAreaInsets.top - 2 {
                hasFullWidthWindow = true
            }
        }
        return !menuBarOnScreen && hasFullWidthWindow
    }
}

/// Free menu-bar width either side of the notch, up to the nearest app menu
/// (left) or status icon (right).
enum MenuBarSpace {
    /// Captured on the main thread; safe to hand to a background queue.
    struct NotchGeometry {
        let notchMinX: CGFloat
        let notchMaxX: CGFloat

        init(screen: NSScreen) {
            let width = NotchDetector.notchWidth(on: screen)
            notchMinX = NotchDetector.centerX(on: screen) - width / 2
            notchMaxX = notchMinX + width
        }
    }

    static func freeSpace(around geometry: NotchGeometry) -> (left: CGFloat, right: CGFloat) {
        let unlimited: CGFloat = 1_000
        var left = unlimited
        var right = unlimited

        func consider(_ frame: CGRect) {
            guard frame.width > 0, frame.minY < 40 else { return }
            if frame.minX >= geometry.notchMaxX - 1 {
                right = min(right, frame.minX - geometry.notchMaxX)
            } else if frame.maxX <= geometry.notchMinX + 1 {
                left = min(left, geometry.notchMinX - frame.maxX)
            }
        }

        // Only the front app's menus matter (status icons are moved by the
        // spacer). Read through Accessibility when it's allowed.
        if AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication {
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.2)
            var menuBar: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXMenuBarAttribute as CFString, &menuBar) == .success,
               let menuBar {
                // swiftlint:disable:next force_cast
                itemFrames(of: menuBar as! AXUIElement).forEach(consider)
            }
        }
        return (left, right)
    }

    /// Frames (top-left global coordinates) of a menu bar's items.
    private static func itemFrames(of bar: AXUIElement) -> [CGRect] {
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar, kAXChildrenAttribute as CFString, &children) == .success,
              let items = children as? [AXUIElement] else { return [] }
        return items.compactMap { item in
            var positionValue: CFTypeRef?
            var sizeValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &positionValue) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sizeValue) == .success,
                  let positionValue, let sizeValue else { return nil }
            var position = CGPoint.zero
            var size = CGSize.zero
            // swiftlint:disable:next force_cast
            AXValueGetValue(positionValue as! AXValue, .cgPoint, &position)
            // swiftlint:disable:next force_cast
            AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
            return CGRect(origin: position, size: size)
        }
    }
}

/// An invisible status item that sits next to the notch while the pill is
/// showing, as wide as the pill's right wing. When the menu bar has room,
/// macOS lays status items out side by side, so the other icons move over
/// instead of being covered; removing it lets them slide back. (With a full
/// menu bar macOS hides the overflow behind the notch, so nothing can move.)
@MainActor
final class MenuBarSpacer {
    static let shared = MenuBarSpacer()
    private var item: NSStatusItem?

    func reserve(width: CGFloat) {
        if let item {
            if abs(item.length - width) > 0.5 { item.length = width }
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: width)
        if let button = item.button {
            button.image = nil
            button.title = ""
            button.isEnabled = false
            button.setAccessibilityElement(false)
        }
        self.item = item
        // Mac Notch's own icon usually sits right beside the notch; with a full
        // menu bar there is no room to move it, so step it aside while the pill
        // covers that spot. Its menu is also in the notch panel's Settings tab.
        AppDelegate.current?.setStatusItemVisible(false)
    }

    func release() {
        AppDelegate.current?.setStatusItemVisible(true)
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
    }
}
