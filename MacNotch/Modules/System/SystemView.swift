// SystemView.swift
// CPU, memory, battery, audio output, keep-awake, USB, quick system controls.

import SwiftUI

struct SystemView: View {
    @StateObject private var stats = SystemStatsService.shared
    @StateObject private var audio = AudioService.shared
    @EnvironmentObject var appState: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                // CPU & Memory
                HStack(spacing: 10) {
                    GaugeCard(title: "CPU", value: stats.cpuUsage / 100, label: String(format: "%.1f%%", stats.cpuUsage), color: cpuColor)
                    GaugeCard(title: "RAM", value: stats.memUsage / 100, label: String(format: "%.0f%%", stats.memUsage), color: .purple)
                }

                // Battery
                if let pct = stats.batteryPercent {
                    BatteryCard(percent: pct, charging: stats.isCharging)
                }

                // Volume slider
                VolumeCard(audio: audio)

                // Keep Awake
                KeepAwakeCard(appState: appState)

                // USB Drives
                USBDrivesCard()
            }
            .padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { stats.beginLiveStats() }
        .onDisappear { stats.endLiveStats() }
    }

    private var cpuColor: Color {
        stats.cpuUsage < 50 ? .green : stats.cpuUsage < 80 ? .orange : .red
    }
}

// MARK: - Cards

struct GaugeCard: View {
    let title: String
    let value: Double   // 0–1
    let label: String
    let color: Color

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.1), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: value)
                    .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.5), value: value)
                Text(label)
                    .font(.notch(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
            }
            .frame(width: 60, height: 60)
            Text(title)
                .font(.notch(size: 11))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .accessibilityLabel("\(title): \(label)")
    }
}

struct BatteryCard: View {
    let percent: Int
    let charging: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: charging ? "battery.100.bolt" : "battery.75")
                .font(.notch(size: 22))
                .foregroundStyle(percent < 20 ? .red : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(percent)%")
                    .font(.notch(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                Text(charging ? "Charging" : "On Battery")
                    .font(.notch(size: 11))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
            }
            Spacer()
            // Low battery warning
            if percent < 20 && !charging {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.notch(size: 16))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .accessibilityLabel("Battery \(percent) percent\(charging ? ", charging" : "")")
    }
}

struct VolumeCard: View {
    @ObservedObject var audio: AudioService

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.2.fill")
                .font(.notch(size: 14))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                .frame(width: 20)
            Slider(value: $audio.systemVolume, in: 0...1) { editing in
                if !editing { audio.setSystemVolume(audio.systemVolume) }
            }
            .tint(.white)
            Text("\(Int(audio.systemVolume * 100))%")
                .font(.notch(size: 11, design: .monospaced))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                .frame(width: 32)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .accessibilityLabel("System volume \(Int(audio.systemVolume * 100)) percent")
    }
}

struct KeepAwakeCard: View {
    @ObservedObject var appState: AppState
    @State private var selectedDuration: KeepAwakeDuration = .indefinite

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "cup.and.saucer.fill")
                .font(.notch(size: 14))
                .foregroundStyle(appState.keepAwakeEnabled ? .yellow : .white.opacity(0.4))

            Toggle(isOn: $appState.keepAwakeEnabled) {
                Text("Keep Awake")
                    .font(.notch(size: 13))
                    .foregroundStyle(.white)
            }
            .toggleStyle(.switch)
            .onChange(of: appState.keepAwakeEnabled) { enabled in
                if enabled {
                    KeepAwakeService.shared.enable(duration: selectedDuration.seconds)
                } else {
                    KeepAwakeService.shared.disable()
                }
            }

            Spacer()

            if appState.keepAwakeEnabled {
                Picker("Keep awake duration", selection: $selectedDuration) {
                    ForEach(KeepAwakeDuration.allCases, id: \.self) { dur in
                        Text(dur.label).tag(dur)
                    }
                }
                .labelsHidden()
                .frame(width: 90)
                .onChange(of: selectedDuration) { dur in
                    KeepAwakeService.shared.enable(duration: dur.seconds)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

enum KeepAwakeDuration: CaseIterable {
    case indefinite, thirtyMin, oneHour, twoHours
    var label: String {
        switch self {
        case .indefinite: return "Indefinite"
        case .thirtyMin:  return "30 min"
        case .oneHour:    return "1 hour"
        case .twoHours:   return "2 hours"
        }
    }
    var seconds: TimeInterval? {
        switch self {
        case .indefinite: return nil
        case .thirtyMin:  return 1800
        case .oneHour:    return 3600
        case .twoHours:   return 7200
        }
    }
}

struct USBDrivesCard: View {
    @State private var drives: [URL] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Volumes")
                .font(.notch(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))

            if drives.isEmpty {
                Text("No external volumes")
                    .font(.notch(size: 12))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
            } else {
                ForEach(drives, id: \.self) { drive in
                    HStack {
                        Image(systemName: "externaldrive.fill")
                            .foregroundStyle(.orange)
                        Text(drive.lastPathComponent)
                            .font(.notch(size: 12))
                            .foregroundStyle(.white)
                        Spacer()
                        Button("Eject") {
                            NSWorkspace.shared.unmountAndEjectDevice(atPath: drive.path)
                        }
                        .font(.notch(size: 11))
                        .buttonStyle(.plain)
                        .foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .onAppear { loadDrives() }
    }

    private func loadDrives() {
        let fm = FileManager.default
        drives = (fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsRootFileSystemKey], options: .skipHiddenVolumes) ?? [])
            .filter { url in
                let isRoot = (try? url.resourceValues(forKeys: [.volumeIsRootFileSystemKey]).volumeIsRootFileSystem) ?? false
                return !isRoot && url.path != "/"
            }
    }
}
