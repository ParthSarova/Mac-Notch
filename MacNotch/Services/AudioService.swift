// AudioService.swift
// Per-app volume mixer and audio output switching via CoreAudio.
// Uses public AudioHardware APIs only.

import Foundation
import CoreAudio
import AudioToolbox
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
    private var observedVolumeAddresses: [AudioObjectPropertyAddress] = []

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

    /// Where a device exposes its output volume. Many Bluetooth headphones have no
    /// single "main" volume control, only left/right channels, so try in order:
    /// macOS's virtual main volume (what the volume keys and Control Center use),
    /// the main channel, then the individual channels.
    private enum VolumeControl {
        case address(AudioObjectPropertyAddress)
        case channels([AudioObjectPropertyAddress])
    }

    private static func outputAddress(_ selector: AudioObjectPropertySelector, element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: element)
    }

    private static func hasSettable(_ device: AudioDeviceID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }

    private static func volumeControl(for device: AudioDeviceID) -> VolumeControl? {
        let virtualMain = outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, element: kAudioObjectPropertyElementMain)
        if hasSettable(device, virtualMain) { return .address(virtualMain) }
        let main = outputAddress(kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain)
        if hasSettable(device, main) { return .address(main) }
        let channels = [1, 2].map { outputAddress(kAudioDevicePropertyVolumeScalar, element: UInt32($0)) }
            .filter { hasSettable(device, $0) }
        return channels.isEmpty ? nil : .channels(channels)
    }

    private static func read(_ device: AudioDeviceID, _ address: AudioObjectPropertyAddress) -> Float32? {
        var address = address
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func write(_ device: AudioDeviceID, _ address: AudioObjectPropertyAddress, _ value: Float32) -> Bool {
        var address = address
        var value = value
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value) == noErr
    }

    func fetchSystemVolume() {
        guard currentDeviceID != kAudioObjectUnknown,
              let control = Self.volumeControl(for: currentDeviceID) else { return }
        let vol: Float32
        switch control {
        case .address(let address):
            guard let value = Self.read(currentDeviceID, address) else { return }
            vol = value
        case .channels(let addresses):
            let values = addresses.compactMap { Self.read(currentDeviceID, $0) }
            guard !values.isEmpty else { return }
            vol = values.reduce(0, +) / Float32(values.count)
        }
        systemVolume = vol
        if vol > 0.001 {
            lastNonZeroVolume = vol
        }
    }

    @discardableResult
    func setSystemVolume(_ volume: Float) -> Bool {
        guard currentDeviceID != kAudioObjectUnknown,
              let control = Self.volumeControl(for: currentDeviceID) else { return false }
        if systemVolume > 0.001 {
            lastNonZeroVolume = systemVolume
        }
        let vol = min(max(volume, 0), 1)
        let succeeded: Bool
        switch control {
        case .address(let address):
            succeeded = Self.write(currentDeviceID, address, vol)
        case .channels(let addresses):
            succeeded = addresses.map { Self.write(currentDeviceID, $0, vol) }.contains(true)
        }
        guard succeeded else { return false }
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

        // Listen wherever this device reports volume (see `volumeControl`).
        let deviceID = currentDeviceID
        let candidates = [
            Self.outputAddress(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, element: kAudioObjectPropertyElementMain),
            Self.outputAddress(kAudioDevicePropertyVolumeScalar, element: kAudioObjectPropertyElementMain),
            Self.outputAddress(kAudioDevicePropertyVolumeScalar, element: 1),
            Self.outputAddress(kAudioDevicePropertyVolumeScalar, element: 2)
        ].filter { address in
            var address = address
            return AudioObjectHasProperty(deviceID, &address)
        }
        guard !candidates.isEmpty else { return }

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
        var registered: [AudioObjectPropertyAddress] = []
        for address in candidates {
            var address = address
            if AudioObjectAddPropertyListenerBlock(deviceID, &address, .main, listener) == noErr {
                registered.append(address)
            }
        }
        guard !registered.isEmpty else { return }
        observedVolumeDeviceID = deviceID
        volumeListenerBlock = listener
        observedVolumeAddresses = registered
    }

    private func removeOutputVolumeObserver() {
        guard observedVolumeDeviceID != kAudioObjectUnknown,
              let volumeListenerBlock else { return }
        for address in observedVolumeAddresses {
            var address = address
            AudioObjectRemovePropertyListenerBlock(observedVolumeDeviceID, &address, .main, volumeListenerBlock)
        }
        observedVolumeAddresses = []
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
