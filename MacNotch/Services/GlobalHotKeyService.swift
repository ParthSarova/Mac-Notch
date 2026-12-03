// GlobalHotKeyService.swift
// Registers a global keyboard shortcut using CGEvent tap (public API).
// Does NOT use private Carbon APIs.

import AppKit
import Carbon
import CoreAudio

final class GlobalHotKeyService {
    static let shared = GlobalHotKeyService()

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var failedVolumeDeviceID: AudioDeviceID?

    var hasWorkingEventTap: Bool {
        guard let eventTap else { return false }
        return CGEvent.tapIsEnabled(tap: eventTap)
    }

    // Track knock state (double modifier tap)
    private var lastModifierTime: Date?
    private var knockCandidateModifier: NSEvent.ModifierFlags = []

    private init() {}

    func register() {
        // Returning from System Settings can grant access after launch. Keep an
        // existing live tap, but create one when access has just become available.
        // On macOS 27, AXIsProcessTrusted can report false while Settings shows
        // this app enabled, so the event tap itself is the reliable capability test.
        if hasWorkingEventTap {
            return
        }

        unregister()
        lastModifierTime = nil
        knockCandidateModifier = []

        // NSEvent.systemDefined is raw CGEvent type 14. CGEvent's public Swift
        // enum doesn't name it, but the event tap can still filter this mask.
        let systemDefinedEventMask: CGEventMask = 1 << 14
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue) |
            systemDefinedEventMask

        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else { return Unmanaged.passRetained(event) }
                let service = Unmanaged<GlobalHotKeyService>.fromOpaque(refcon).takeUnretainedValue()
                return service.handleEvent(proxy: proxy, type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        )

        if let tap = eventTap {
            runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        } else {
            let message = AXIsProcessTrusted()
                ? "Event tap unavailable — volume keys will use the native macOS HUD."
                : "Accessibility permission is not effective yet — global hotkeys are unavailable."
            print("[HotKey] \(message)")
        }
    }

    func unregister() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            if let source = runLoopSource {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
            }
        }
        eventTap = nil
        runLoopSource = nil
        lastModifierTime = nil
        knockCandidateModifier = []
    }

    private func handleEvent(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return Unmanaged.passRetained(event)
        }

        if type.rawValue == 14,
           AppState.shared.hudReplacementEnabled,
           let volumeKey = volumeKey(from: event) {
            guard let output = defaultOutputVolumeCapability(),
                  output.isSettable,
                  failedVolumeDeviceID != output.deviceID else {
                return Unmanaged.passRetained(event)
            }

            // Consume the hardware event before macOS can show its native HUD,
            // then apply the same 1/16 volume step through CoreAudio ourselves.
            DispatchQueue.main.async {
                let didChange = AudioService.shared.handleInterceptedVolumeKey(volumeKey)
                if !didChange {
                    self.failedVolumeDeviceID = output.deviceID
                    print("[HotKey] Volume replacement unavailable for this output; volume keys now pass through to macOS.")
                }
            }
            return nil
        }

        if type == .keyDown {
            let flags = event.flags
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)

            // ⌘⇧P opens the command palette from any app.
            let paletteModifiers: CGEventFlags = [.maskCommand, .maskShift]
            if keyCode == 35 && flags.contains(paletteModifiers) { // kVK_ANSI_P
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: Notification.Name("NotchShouldExpandWithFocus"), object: nil)
                    CommandPaletteService.shared.show()
                }
                return nil
            }

            // ⌃⌥Space (default)
            let targetMods: CGEventFlags = [.maskControl, .maskAlternate]
            let isSpace = keyCode == 49  // kVK_Space
            if flags.contains(targetMods) && isSpace {
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: Notification.Name("NotchToggle"), object: nil)
                }
                return nil  // Consume event
            }
        }

        if type == .flagsChanged {
            handleKnockDetection(event: event)
        }

        return Unmanaged.passRetained(event)
    }

    private func volumeKey(from event: CGEvent) -> InterceptedVolumeKey? {
        guard let nsEvent = NSEvent(cgEvent: event),
              nsEvent.type == .systemDefined,
              nsEvent.subtype.rawValue == 8 else { return nil }

        // Auxiliary-control events pack the key type into the high word and
        // the key-down/up state into bits 8–15 of the low word.
        let data = nsEvent.data1
        let keyType = (data & 0xFFFF_0000) >> 16
        let keyState = (data & 0x0000_FF00) >> 8
        guard keyState == 0x0A else { return nil } // key down only

        switch keyType {
        case 0: return .volumeUp
        case 1: return .volumeDown
        case 7: return .mute
        default: return nil
        }
    }

    private func defaultOutputVolumeCapability() -> (deviceID: AudioDeviceID, isSettable: Bool)? {
        var deviceID = kAudioObjectUnknown
        var deviceSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        var defaultDeviceAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultDeviceAddress,
            0,
            nil,
            &deviceSize,
            &deviceID
        ) == noErr, deviceID != kAudioObjectUnknown else { return nil }

        var volumeAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var isSettable = DarwinBoolean(false)
        let status = AudioObjectIsPropertySettable(deviceID, &volumeAddress, &isSettable)
        return (deviceID, status == noErr && isSettable.boolValue)
    }

    // MARK: - Knock (double-tap modifier)
    private func handleKnockDetection(event: CGEvent) {
        let flags = event.flags

        // Detect double right-shift tap
        let now = Date()
        if flags.contains(.maskShift) {
            if let last = lastModifierTime, now.timeIntervalSince(last) < 0.35 {
                // Double tap detected
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: Notification.Name("NotchKnock"), object: nil)
                }
                lastModifierTime = nil
            } else {
                lastModifierTime = now
            }
        }
    }
}
