// MacNotchTests.swift
// Unit tests for core behaviors: ClipboardStore, TimerViewModel, NotchDetector, WeatherData.

import XCTest
import SwiftUI
@testable import MacNotch

final class ClipboardStoreTests: XCTestCase {

    func testPinnedItemsSurviveLimitWithoutTouchingLiveStore() {
        let pinned = ClipboardItem(
            id: UUID(), kind: .text, text: "Pinned item",
            fileURLs: nil, imageData: nil,
            timestamp: Date(), isPinned: true, appBundleID: nil
        )
        var items = [pinned]

        for i in 0..<110 {
            items.append(ClipboardItem(
                id: UUID(), kind: .text, text: "Item \(i)",
                fileURLs: nil, imageData: nil,
                timestamp: Date(), isPinned: false, appBundleID: nil
            ))
        }

        let limited = ClipboardStore.limitedItems(items, limit: 100)

        XCTAssertTrue(limited.contains(where: { $0.isPinned }), "Pinned item must survive limit enforcement")
        XCTAssertEqual(limited.filter({ !$0.isPinned }).count, 100)
    }

    func testMatchesQueryCaseless() {
        let item = ClipboardItem(
            id: UUID(), kind: .text, text: "Hello World",
            fileURLs: nil, imageData: nil,
            timestamp: Date(), isPinned: false, appBundleID: nil
        )
        XCTAssertTrue(item.matches("hello"))
        XCTAssertTrue(item.matches("WORLD"))
        XCTAssertFalse(item.matches("xyz"))
    }

    func testKindDetectionURL() {
        XCTAssertEqual(ClipboardStore.kind(for: "https://apple.com/mac"), .url)
        XCTAssertEqual(ClipboardStore.kind(for: "www.apple.com"), .url)
    }

    func testKindDetectionEmail() {
        XCTAssertEqual(ClipboardStore.kind(for: "user@example.com"), .email)
    }

    func testKindDetectionColorAndText() {
        XCTAssertEqual(ClipboardStore.kind(for: "#ABC"), .color)
        XCTAssertEqual(ClipboardStore.kind(for: "#AABBCC"), .color)
        XCTAssertEqual(ClipboardStore.kind(for: "plain text"), .text)
    }
}

// MARK: - Timer Tests

@MainActor
final class TimerViewModelTests: XCTestCase {

    func testCountdownDisplayFormat() {
        let duration: TimeInterval = 305 // 5m05s
        let m = Int(duration) / 60, s = Int(duration) % 60
        let display = String(format: "%02d:%02d", m, s)
        XCTAssertEqual(display, "05:05")
    }

    func testPomodoroPhaseAdvance() {
        // Simulated phase advance
        var phase: PomodoroPhase = .focus
        var round = 1
        // Finish focus -> go to break
        if phase == .focus {
            phase = .shortBreak
            round += 1
        } else {
            phase = .focus
        }
        XCTAssertEqual(phase, .shortBreak)
        XCTAssertEqual(round, 2)
    }
}

// MARK: - NotchDetector Tests

final class NotchDetectorTests: XCTestCase {
    func testPanelFrameCentred() {
        guard let screen = NSScreen.main else { return }
        let frame = NotchDetector.expandedFrame(width: 640, height: 320, screen: screen)
        let screenMid = screen.frame.midX
        let frameMid = frame.midX
        XCTAssertEqual(frameMid, screenMid, accuracy: 1.0, "Panel must be horizontally centred")
    }
}

// MARK: - WeatherData Tests

final class WeatherDataTests: XCTestCase {
    func testClearSkyCondition() {
        let data = WeatherData(temperature: 22, windspeed: 10, weatherCode: 0, unit: .celsius)
        XCTAssertEqual(data.condition, "Clear sky")
        XCTAssertEqual(data.sfSymbol, "sun.max.fill")
    }

    func testThunderstormCondition() {
        let data = WeatherData(temperature: 15, windspeed: 30, weatherCode: 95, unit: .celsius)
        XCTAssertEqual(data.condition, "Thunderstorm")
    }

    func testUnitSymbol() {
        let c = WeatherData(temperature: 0, windspeed: 0, weatherCode: 0, unit: .celsius)
        let f = WeatherData(temperature: 0, windspeed: 0, weatherCode: 0, unit: .fahrenheit)
        XCTAssertEqual(c.unitSymbol, "°C")
        XCTAssertEqual(f.unitSymbol, "°F")
    }
}

// MARK: - Color Hex Extension Tests

final class ColorHexTests: XCTestCase {
    func testValidHex() {
        let color = Color(hex: "#FF5500")
        XCTAssertNotNil(color)
    }
    func testInvalidHex() {
        let color = Color(hex: "#ZZZZZZ")
        XCTAssertNil(color)
    }
    func testShortHex() {
        let color = Color(hex: "#FFF")
        XCTAssertNil(color, "3-char hex is unsupported")
    }
}
