// CallActivityService.swift
// Tracks FaceTime and third-party calls without capturing or recording audio.

import AppKit
import Combine
import CoreAudio
import Foundation
import GroupActivities

private struct BrowserCallTarget {
    let appName: String
    let bundleIdentifier: String
    let appleScriptName: String
}

private enum CallProcessDetector {
    private static let targets = [
        BrowserCallTarget(appName: "Google Chrome", bundleIdentifier: "com.google.Chrome", appleScriptName: "Google Chrome"),
        BrowserCallTarget(appName: "Brave", bundleIdentifier: "com.brave.Browser", appleScriptName: "Brave Browser"),
        BrowserCallTarget(appName: "Microsoft Edge", bundleIdentifier: "com.microsoft.edgemac", appleScriptName: "Microsoft Edge"),
        BrowserCallTarget(appName: "Arc", bundleIdentifier: "company.thebrowser.Browser", appleScriptName: "Arc"),
        BrowserCallTarget(appName: "Vivaldi", bundleIdentifier: "com.vivaldi.Vivaldi", appleScriptName: "Vivaldi"),
        BrowserCallTarget(appName: "Opera", bundleIdentifier: "com.operasoftware.Opera", appleScriptName: "Opera"),
        BrowserCallTarget(appName: "Safari", bundleIdentifier: "com.apple.Safari", appleScriptName: "Safari")
    ]

    static func activeCallName() -> String? {
        guard #available(macOS 14.2, *) else { return nil }
        let processes = activeInputProcesses()

        // Prefer a known calling client when more than one process has the mic open.
        for process in processes {
            if let name = nativeCallName(for: process) {
                return name
            }
        }

        // Browser microphone use only counts as a call when a supported meeting page is open.
        for process in processes {
            guard let target = browserTarget(for: process),
                  let name = cachedMeetingName(in: target) else { continue }
            return name
        }
        return nil
    }

    /// Listing every tab URL over Apple Events is costly, so reuse the answer for a
    /// while as long as the same browser keeps the microphone open.
    private static var meetingNameCache: [String: (name: String?, checkedAt: Date)] = [:]
    private static let meetingNameCacheLifetime: TimeInterval = 15

    private static func cachedMeetingName(in target: BrowserCallTarget) -> String? {
        if let cached = meetingNameCache[target.bundleIdentifier],
           Date().timeIntervalSince(cached.checkedAt) < meetingNameCacheLifetime {
            return cached.name
        }
        let name = activeMeetingURL(in: target).flatMap(meetingName(for:))
        meetingNameCache[target.bundleIdentifier] = (name, Date())
        return name
    }

    @available(macOS 14.2, *)
    private static func activeInputProcesses() -> [String] {
        var listAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var listSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &listAddress, 0, nil, &listSize
        ) == noErr else { return [] }

        let count = Int(listSize) / MemoryLayout<AudioObjectID>.stride
        guard count > 0 else { return [] }
        var objectIDs = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        let listStatus = objectIDs.withUnsafeMutableBufferPointer { buffer in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &listAddress,
                0,
                nil,
                &listSize,
                buffer.baseAddress!
            )
        }
        guard listStatus == noErr else { return [] }

        return objectIDs.compactMap { objectID in
            guard processIsUsingInput(objectID) else { return nil }
            return processBundleIdentifier(objectID)
        }
    }

    private static func processIsUsingInput(_ objectID: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningInput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var isRunning: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(
            objectID, &address, 0, nil, &dataSize, &isRunning
        )
        return status == noErr && isRunning != 0
    }

    private static func processBundleIdentifier(_ objectID: AudioObjectID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: CFString?
        var dataSize = UInt32(MemoryLayout<CFString?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value as String
    }

    private static func nativeCallName(for bundleIdentifier: String) -> String? {
        let id = bundleIdentifier.lowercased()
        if id.contains("whatsapp") { return "WhatsApp" }
        if id.contains("discord") { return "Discord" }
        if id.contains("zoom") { return "Zoom" }
        if id.contains("teams") { return "Microsoft Teams" }
        if id.contains("webex") { return "Webex" }
        if id.contains("slack") { return "Slack" }
        if id.contains("skype") { return "Skype" }
        if id.contains("signal") { return "Signal" }
        if id.contains("telegram") { return "Telegram" }
        if id.contains("facetime") { return "FaceTime" }
        return nil
    }

    private static func browserTarget(for bundleIdentifier: String) -> BrowserCallTarget? {
        let id = bundleIdentifier.lowercased()
        return targets.first { target in
            let targetID = target.bundleIdentifier.lowercased()
            return id == targetID || id.hasPrefix(targetID + ".")
        }
    }

    private static func activeMeetingURL(in target: BrowserCallTarget) -> URL? {
        guard !NSRunningApplication.runningApplications(
            withBundleIdentifier: target.bundleIdentifier
        ).isEmpty else { return nil }

        let script = #"""
        tell application "\#(target.appleScriptName)"
            if not running then return ""
            set meetingURLs to {}
            repeat with browserWindow in windows
                repeat with browserTab in tabs of browserWindow
                    set end of meetingURLs to URL of browserTab
                end repeat
            end repeat
            return meetingURLs
        end tell
        """#
        // Runs on the shared serial AppleScript queue (see startCallDetection).
        guard let result = runAppleScriptDescriptor(script) else { return nil }

        for value in stringValues(in: result) {
            guard let url = URL(string: value), meetingName(for: url) != nil else { continue }
            return url
        }
        return nil
    }

    private static func stringValues(in descriptor: NSAppleEventDescriptor) -> [String] {
        if descriptor.numberOfItems > 0 {
            var values: [String] = []
            for index in 1...descriptor.numberOfItems {
                if let item = descriptor.atIndex(index) {
                    values.append(contentsOf: stringValues(in: item))
                }
            }
            return values
        }
        guard let value = descriptor.stringValue, !value.isEmpty else { return [] }
        return [value]
    }

    private static func meetingName(for url: URL) -> String? {
        let host = (url.host ?? "").lowercased()
        let path = url.path.lowercased()
        if host == "meet.google.com" || host.hasSuffix(".meet.google.com") { return "Google Meet" }
        if host == "web.whatsapp.com" { return "WhatsApp" }
        if host == "discord.com" || host.hasSuffix(".discord.com") || host == "discordapp.com" {
            return path.contains("/channels/") || path.contains("/activities/") ? "Discord" : nil
        }
        if host == "teams.microsoft.com" || host.hasSuffix(".teams.microsoft.com")
            || host == "teams.live.com" || host.hasSuffix(".teams.live.com") { return "Microsoft Teams" }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") { return "Zoom" }
        if host == "webex.com" || host.hasSuffix(".webex.com") { return "Webex" }
        if host == "app.slack.com" && path.contains("/huddle") { return "Slack" }
        if host == "meet.jit.si" || host.hasSuffix(".meet.jit.si") { return "Jitsi Meet" }
        if host == "whereby.com" || host.hasSuffix(".whereby.com") { return "Whereby" }
        if host == "app.goto.com" || host == "gotomeeting.com" || host.hasSuffix(".gotomeeting.com") {
            return "GoTo Meeting"
        }
        if host == "meet.8x8.com" || host.hasSuffix(".8x8.com") { return "8x8 Meet" }
        if host == "chime.aws" || host.hasSuffix(".chime.aws") { return "Amazon Chime" }
        return nil
    }
}

@MainActor
final class CallActivityService: ObservableObject {
    static let shared = CallActivityService()

    @Published private(set) var isCallActive = false
    @Published private(set) var elapsedSeconds = 0
    @Published private(set) var callAppName: String?

    private let groupStateObserver = GroupStateObserver()
    private var stateCancellable: AnyCancellable?
    private var ticker: AnyCancellable?
    private var callScanTimer: DispatchSourceTimer?
    private var faceTimeCallIsActive = false
    private var thirdPartyCallName: String?
    private var callDetectedAt: Date?

    private init() {
        stateCancellable = groupStateObserver.$isEligibleForGroupSession
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isEligible in
                self?.faceTimeCallIsActive = isEligible
                self?.updateVisibleCall()
            }
        startCallDetection()
    }

    deinit {
        callScanTimer?.cancel()
    }

    var formattedDuration: String {
        let hours = elapsedSeconds / 3_600
        let minutes = (elapsedSeconds % 3_600) / 60
        let seconds = elapsedSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    private func startCallDetection() {
        // Browser meeting detection uses NSAppleScript, which must never run
        // concurrently with the media scripts, so share their serial queue.
        let timer = DispatchSource.makeTimerSource(queue: appleScriptQueue)
        timer.schedule(deadline: .now() + .seconds(2), repeating: .seconds(3), leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            let detectedName = CallProcessDetector.activeCallName()
            Task { @MainActor [weak self] in
                self?.thirdPartyCallName = detectedName
                self?.updateVisibleCall()
            }
        }
        callScanTimer = timer
        timer.resume()
    }

    private func updateVisibleCall() {
        let nextName = faceTimeCallIsActive ? "FaceTime" : thirdPartyCallName
        guard nextName != callAppName else { return }
        callAppName = nextName

        if nextName != nil {
            if !isCallActive {
                callDetectedAt = Date()
                elapsedSeconds = 0
                ticker = Timer.publish(every: 1, on: .main, in: .common)
                    .autoconnect()
                    .sink { [weak self] now in
                        self?.updateElapsed(at: now)
                    }
            }
            isCallActive = true
        } else {
            isCallActive = false
            ticker?.cancel()
            ticker = nil
            callDetectedAt = nil
            elapsedSeconds = 0
        }
    }

    private func updateElapsed(at now: Date) {
        guard let callDetectedAt else { return }
        elapsedSeconds = max(0, Int(now.timeIntervalSince(callDetectedAt)))
    }
}
