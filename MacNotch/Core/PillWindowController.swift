// PillWindowController.swift
// Floating pill for Macs without a physical notch.
// Positioned at the top-centre of the primary display, draggable.

import AppKit
import SwiftUI

final class PillWindowController: NSWindowController {

    private var dragOffset: CGPoint = .zero

    init() {
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let frame = Self.pillFrame(screen: screen)

        let window = PillWindow(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.ignoresMouseEvents = false
        window.isMovableByWindowBackground = true

        super.init(window: window)

        let contentView = NotchView()
            .environmentObject(AppState.shared)
        window.contentView = WindowContentHost.container(
            for: contentView,
            size: frame.size,
            clipToNotchShape: true
        )
    }

    required init?(coder: NSCoder) { fatalError() }

    func expand() {
        guard let w = window, let screen = w.screen ?? NSScreen.main else { return }
        let appState = AppState.shared
        let frame = Self.expandedPillFrame(width: appState.expandedWidth,
                                           height: appState.expandedHeight,
                                           screen: screen)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = AnimationConstants.expandDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            w.animator().setFrame(frame, display: true)
        }
        appState.isExpanded = true
    }

    func collapse() {
        guard let w = window, let screen = w.screen ?? NSScreen.main else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = AnimationConstants.expandDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            w.animator().setFrame(Self.pillFrame(screen: screen), display: true)
        }
        AppState.shared.isExpanded = false
    }

    private static func pillFrame(screen: NSScreen) -> NSRect {
        let sw = screen.frame.width
        let pillW: CGFloat = 180
        let pillH: CGFloat = 34
        let x = (sw - pillW) / 2
        let y = screen.frame.maxY - pillH - 4
        return NSRect(x: x, y: y, width: pillW, height: pillH)
    }

    private static func expandedPillFrame(width: CGFloat, height: CGFloat, screen: NSScreen) -> NSRect {
        let sw = screen.frame.width
        let x = (sw - width) / 2
        let y = screen.frame.maxY - height - 4
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

final class PillWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
