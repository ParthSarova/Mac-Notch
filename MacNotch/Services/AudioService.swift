// AudioService.swift
// Per-app volume mixer and audio output switching via CoreAudio.
// Uses public AudioHardware APIs only.

import Foundation
import CoreAudio
import Combine

enum InterceptedVolumeKey {
    case volumeUp
    case volumeDown
    case mute
}

@MainActor
final class AudioService: ObservableObject {
    static let shared = AudioService()

    @Published var outputDevices: [AudioOutputDevice] = []
    @Published var currentDeviceID: AudioDeviceID = kAudioObjectUnknown
    @Published var systemVolume: Float = 0.5

    private var lastNonZeroVolume: Float = 0.5

    private init() {
        fetchDevices()
        observeDeviceChanges()
    }

    private var observedVolumeDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?

    // MARK: - Devices
    func fetchDevices() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize)
        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &ids)

        outputDevices = ids.compactMap { id -> AudioOutputDevice? in
            // Check if device has output streams
            var outAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            var sz: UInt32 = 0
            let result = AudioObjectGetPropertyDataSize(id, &outAddr, 0, nil, &sz)
            guard result == noErr, sz > 0 else { return nil }
            return AudioOutputDevice(id: id, name: deviceName(for: id))
        }

        // Current default output
        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var defID: AudioDeviceID = kAudioObjectUnknown
        var defSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultAddr, 0, nil, &defSize, &defID)
        currentDeviceID = defID
        observeOutputVolume()
        fetchSystemVolume()
    }

    private func deviceName(for id: AudioDeviceID) -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name)
        if status == noErr, let name = name {
            return name.takeRetainedValue() as String
        }
        return "Audio Device"
    }

    func setDefaultOutput(deviceID: AudioDeviceID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = deviceID
        AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                   UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        currentDeviceID = deviceID
        observeOutputVolume()
        fetchSystemVolume()
    }

    // MARK: - System Volume
    func fetchSystemVolume() {
        guard currentDeviceID != kAudioObjectUnknown else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var vol: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectGetPropertyData(currentDeviceID, &address, 0, nil, &size, &vol)
        systemVolume = vol
        if vol > 0.001 {
            lastNonZeroVolume = vol
        }
    }

    @discardableResult
    func setSystemVolume(_ volume: Float) -> Bool {
        guard currentDeviceID != kAudioObjectUnknown else { return false }
        if systemVolume > 0.001 {
            lastNonZeroVolume = systemVolume
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let vol = min(max(volume, 0), 1)
        var requestedVolume = vol
        let status = AudioObjectSetPropertyData(currentDeviceID, &address, 0, nil,
                                                UInt32(MemoryLayout<Float32>.size), &requestedVolume)
        guard status == noErr else { return false }
        systemVolume = vol
        if vol > 0.001 {
            lastNonZeroVolume = vol
        }
        HUDService.shared.showVolumeHUD(level: vol, isMuted: vol <= 0.001)
        return true
    }

    /// Apply a hardware volume key that was intercepted to replace the native HUD.
    @discardableResult
    func handleInterceptedVolumeKey(_ key: InterceptedVolumeKey) -> Bool {
        fetchSystemVolume()

        switch key {
        case .volumeUp:
            return setSystemVolume(systemVolume + 1.0 / 16.0)
        case .volumeDown:
            return setSystemVolume(systemVolume - 1.0 / 16.0)
        case .mute:
            if systemVolume <= 0.001 {
                return setSystemVolume(lastNonZeroVolume)
            } else {
                lastNonZeroVolume = systemVolume
                return setSystemVolume(0)
            }
        }
    }

    private func observeOutputVolume() {
        guard currentDeviceID != kAudioObjectUnknown,
              observedVolumeDeviceID != currentDeviceID else { return }
        removeOutputVolumeObserver()

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(currentDeviceID, &address) else { return }

        let deviceID = currentDeviceID
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let previousVolume = self.systemVolume
                self.fetchSystemVolume()
                guard abs(self.systemVolume - previousVolume) > 0.001 else { return }
                // Keep the custom animation in sync with volume changes from
                // Control Center, displays, and volume keys that macOS handles
                // natively. Programmatic writes already publish the HUD, so the
                // equality check above avoids replaying their animation.
                HUDService.shared.showVolumeHUD(
                    level: self.systemVolume,
                    isMuted: self.systemVolume <= 0.001
                )
            }
        }
        let status = AudioObjectAddPropertyListenerBlock(deviceID, &address, .main, listener)
        guard status == noErr else { return }
        observedVolumeDeviceID = deviceID
        volumeListenerBlock = listener
    }

    private func removeOutputVolumeObserver() {
        guard observedVolumeDeviceID != kAudioObjectUnknown,
              let volumeListenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            observedVolumeDeviceID,
            &address,
            .main,
            volumeListenerBlock
        )
        self.volumeListenerBlock = nil
        observedVolumeDeviceID = kAudioObjectUnknown
    }

    private func observeDeviceChanges() {
        // Let CoreAudio tell us when devices or the default output change instead
        // of polling every few seconds.
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.fetchDevices() }
        }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject), &address, .main, listener
            )
        }
    }
}

struct AudioOutputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
}
