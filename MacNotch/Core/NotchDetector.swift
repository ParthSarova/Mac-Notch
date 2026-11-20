// NotchDetector.swift
// Precise notch and screen geometry detection using public display APIs.

import AppKit

enum NotchDetector {
    /// Returns the screen that hosts the notch (or the primary display).
    static func targetScreen() -> NSScreen {
        if #available(macOS 12.0, *) {
            if let notchScreen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
                return notchScreen
            }
        }
        return NSScreen.screens.first ?? NSScreen.main ?? NSScreen()
    }

    /// Returns true if the target display has a physical notch.
    static func hasPhysicalNotch() -> Bool {
        let screen = targetScreen()
        return hasPhysicalNotch(on: screen)
    }

    static func hasPhysicalNotch(on screen: NSScreen) -> Bool {
        if #available(macOS 12.0, *) {
            return screen.safeAreaInsets.top > 0
        }
        return false
    }

    /// Dynamic physical notch size (e.g. 179x32 on 13" MacBook Air).
    static func notchSize(on screen: NSScreen = targetScreen()) -> CGSize {
        if #available(macOS 12.0, *) {
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                let w = right.minX - left.maxX
                let h = screen.safeAreaInsets.top
                return CGSize(width: w, height: h)
            }
        }
        return CGSize(width: 180, height: 34)
    }

    static func notchHeight(on screen: NSScreen = targetScreen()) -> CGFloat {
        notchSize(on: screen).height
    }

    static func notchWidth(on screen: NSScreen = targetScreen()) -> CGFloat {
        notchSize(on: screen).width
    }

    /// Exact horizontal center of the notch or screen in screen coordinates.
    static func centerX(on screen: NSScreen = targetScreen()) -> CGFloat {
        if #available(macOS 12.0, *) {
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                return (left.maxX + right.minX) / 2.0
            }
        }
        return screen.frame.minX + (screen.frame.width / 2.0)
    }

    /// Exact frame for collapsed idle state (fits 100% inside physical notch on notch Macs).
    static func collapsedFrame(screen: NSScreen = targetScreen()) -> NSRect {
        let hasNotch = hasPhysicalNotch(on: screen)
        let midX = centerX(on: screen)
        let topY = screen.frame.maxY
        
        if hasNotch {
            // Match the physical notch bounds exactly: 0px peeking below notch!
            let size = notchSize(on: screen)
            let x = midX - (size.width / 2.0)
            let y = topY - size.height
            return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
        } else {
            // Floating pill for non-notch Macs
            let w: CGFloat = 180
            let h: CGFloat = 34
            let x = midX - (w / 2.0)
            let y = topY - h - 4
            return NSRect(x: round(x), y: round(y), width: w, height: h)
        }
    }

    /// Frame for the expanded dynamic island panel.
    static func expandedFrame(width: CGFloat, height: CGFloat, screen: NSScreen = targetScreen()) -> NSRect {
        let margin: CGFloat = 12
        let maximumWidth = max(160, screen.frame.width - margin * 2)
        let maximumHeight = max(160, screen.frame.height - 80)
        let frameWidth = min(max(width, 1), maximumWidth)
        let frameHeight = min(max(height, 1), maximumHeight)
        let midX = centerX(on: screen)
        let proposedX = midX - frameWidth / 2
        let x = min(max(proposedX, screen.frame.minX + margin), screen.frame.maxX - frameWidth - margin)
        let topY = screen.frame.maxY - (hasPhysicalNotch(on: screen) ? 0 : 4)
        let y = max(screen.frame.minY + margin, topY - frameHeight)
        return NSRect(x: round(x), y: round(y), width: frameWidth, height: frameHeight)
    }
}
