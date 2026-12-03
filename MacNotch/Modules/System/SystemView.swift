// SystemView.swift
// CPU, memory, battery, audio output, keep-awake, USB, quick system controls.

import SwiftUI

struct SystemView: View {
    @StateObject private var stats = SystemStatsService.shared
    @StateObject private var audio = AudioService.shared
    @EnvironmentObject var appState: AppState

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    GaugeCard(
                        title: "CPU",
                        systemName: "cpu",
                        value: stats.cpuUsage / 100,
                        label: "\(Int(stats.cpuUsage.rounded()))%",
                        tint: loadTint(stats.cpuUsage)
                    )
                    GaugeCard(
                        title: "Memory",
                        systemName: "memorychip",
                        value: stats.memUsage / 100,
                        label: "\(Int(stats.memUsage.rounded()))%",
                        tint: NotchTab.github.accent
                    )
                    if let pct = stats.batteryPercent {
                        BatteryCard(percent: pct, charging: stats.isCharging, onPower: stats.isConnectedToPower)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    VolumeCard(audio: audio)
                    KeepAwakeCard(appState: appState)
                }
                .fixedSize(horizontal: false, vertical: true)

                USBDrivesCard()
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { stats.beginLiveStats() }
        .onDisappear { stats.endLiveStats() }
    }

    private func loadTint(_ load: Double) -> Color {
        load < 50 ? NotchTab.system.accent : load < 80 ? NotchTab.timers.accent : NotchTab.calendar.accent
    }
}

// MARK: - Cards

struct GaugeCard: View {
    let title: String
    let systemName: String
    let value: Double   // 0–1
    let label: String
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                GlowRing(progress: value, tint: tint, lineWidth: 6)
                Image(systemName: systemName)
                    .font(.notch(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.notch(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                SectionLabel(text: title)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .notchCard(tint: tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(label)")
    }
}

struct BatteryCard: View {
    let percent: Int
    let charging: Bool
    var onPower = false

    private var tint: Color {
        if charging || onPower { return NotchTab.system.accent }
        if percent < 20 { return NotchTab.calendar.accent }
        if percent < 40 { return NotchTab.timers.accent }
        return NotchTab.system.accent
    }

    private var status: String {
        if charging { return "Charging" }
        if onPower { return "On power" }
        return percent < 20 ? "Low battery" : "On battery"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("\(percent)%")
                    .font(.notch(size: 20, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.notch(size: 12, weight: .bold))
                        .foregroundStyle(tint)
                }
                Spacer(minLength: 0)
            }
            // Battery-shaped fill bar.
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule()
                        .fill(LinearGradient(colors: [tint.opacity(0.7), tint], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(geometry.size.width * CGFloat(percent) / 100, 6))
                        .shadow(color: tint.opacity(0.6), radius: 5)
                }
            }
            .frame(height: 7)
            SectionLabel(text: status)
        }
        .frame(maxWidth: .infinity)
        .notchCard(tint: tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(percent) percent, \(status)")
    }
}

struct VolumeCard: View {
    @ObservedObject var audio: AudioService

    private var symbol: String {
        switch audio.systemVolume {
        case ..<0.01: return "speaker.slash.fill"
        case ..<0.34: return "speaker.wave.1.fill"
        case ..<0.67: return "speaker.wave.2.fill"
        default: return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(systemName: symbol, tint: NotchTab.clipboard.accent)
            Slider(value: $audio.systemVolume, in: 0...1) { editing in
                if !editing { audio.setSystemVolume(audio.systemVolume) }
            }
            .tint(NotchTab.clipboard.accent)
            .accessibilityLabel("System volume")
            Text("\(Int(audio.systemVolume * 100))%")
                .font(.notch(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(notchTextOpacity(0.75)))
                .frame(width: 36, alignment: .trailing)
        }
        .frame(maxWidth: .infinity)
        .notchCard()
    }
}

struct KeepAwakeCard: View {
    @ObservedObject var appState: AppState
    @State private var selectedDuration: KeepAwakeDuration = .indefinite

    private var tint: Color { NotchTab.notes.accent }

    var body: some View {
        HStack(spacing: 10) {
            IconBadge(
                systemName: "cup.and.saucer.fill",
                tint: appState.keepAwakeEnabled ? tint : .white.opacity(0.7)
            )
            VStack(alignment: .leading, spacing: 1) {
                Text("Keep Awake")
                    .font(.notch(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                if appState.keepAwakeEnabled {
                    Menu {
                        ForEach(KeepAwakeDuration.allCases, id: \.self) { duration in
                            Button(duration.label) { selectedDuration = duration }
                        }
                    } label: {
                        Text(selectedDuration.label)
                            .font(.notch(size: 11, weight: .medium))
                            .foregroundStyle(tint)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    .fixedSize()
                    .accessibilityLabel("Keep awake duration, \(selectedDuration.label)")
                } else {
                    Text("Off")
                        .font(.notch(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                }
            }
            Spacer(minLength: 4)
            Toggle("Keep Awake", isOn: $appState.keepAwakeEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(tint)
                .controlSize(.small)
        }
        .frame(width: 210)
        .notchCard(tint: appState.keepAwakeEnabled ? tint : nil)
        .animation(.easeInOut(duration: 0.25), value: appState.keepAwakeEnabled)
        .onChange(of: appState.keepAwakeEnabled) { enabled in
            if enabled {
                KeepAwakeService.shared.enable(duration: selectedDuration.seconds)
            } else {
                KeepAwakeService.shared.disable()
            }
        }
        .onChange(of: selectedDuration) { duration in
            if appState.keepAwakeEnabled { KeepAwakeService.shared.enable(duration: duration.seconds) }
        }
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconBadge(systemName: "externaldrive.fill", tint: NotchTab.shelf.accent)
                Text(drives.isEmpty ? "No external drives" : "External drives")
                    .font(.notch(size: 13, weight: .semibold))
                    .foregroundStyle(drives.isEmpty ? .white.opacity(notchTextOpacity(0.65)) : .white)
                Spacer()
            }
            ForEach(drives, id: \.self) { drive in
                HStack {
                    Text(drive.lastPathComponent)
                        .font(.notch(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        NSWorkspace.shared.unmountAndEjectDevice(atPath: drive.path)
                        loadDrives()
                    } label: {
                        Label("Eject", systemImage: "eject.fill")
                            .font(.notch(size: 11, weight: .semibold))
                            .foregroundStyle(NotchTab.shelf.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Eject \(drive.lastPathComponent)")
                }
                .padding(.leading, 38)
            }
        }
        .notchCard()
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
