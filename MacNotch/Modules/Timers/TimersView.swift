// TimersView.swift
// Countdown timer, stopwatch, and Pomodoro with session history.

import SwiftUI
import Combine
import UserNotifications

// MARK: - TimerViewModel

@MainActor
final class TimerViewModel: ObservableObject {
    static let shared = TimerViewModel()

    enum Mode: String, CaseIterable {
        case countdown = "Countdown"
        case stopwatch = "Stopwatch"
        case pomodoro  = "Pomodoro"
    }

    @Published var mode: Mode = .countdown
    @Published var isRunning = false
    @Published var displayTime: String = "00:00"
    @Published var progress: Double = 1.0
    @Published var pomodoroPhase: PomodoroPhase = .focus
    @Published var pomodoroRound: Int = 1
    @Published var sessionHistory: [TimerSession] = []

    // Countdown configuration
    @Published var countdownMinutes: Int = 5
    @Published var countdownSeconds: Int = 0

    private var timer: AnyCancellable?
    private var startDate: Date?
    private var endDate: Date?
    private var totalDuration: TimeInterval = 0
    private var accumulatedTime: TimeInterval = 0
    private var hasActiveTimer = false
    private var activeMode: Mode?

    init() {}

    // MARK: - Controls
    func start() {
        guard !isRunning else { return }
        let isResuming = hasActiveTimer && activeMode == mode
        switch mode {
        case .countdown:
            if !isResuming {
                let duration = TimeInterval(countdownMinutes * 60 + countdownSeconds)
                guard duration > 0 else { return }
                totalDuration = duration
                accumulatedTime = 0
                hasActiveTimer = true
                activeMode = mode
            }
            startDate = Date()
            endDate = Date().addingTimeInterval(max(0, totalDuration - accumulatedTime))
            if let endDate { AppState.shared.currentTimerState = .countdown(end: endDate) }
            scheduleNotification(title: "Timer Done!", body: "Your countdown finished.", delay: max(1, totalDuration - accumulatedTime))
        case .stopwatch:
            if !isResuming {
                accumulatedTime = 0
                hasActiveTimer = true
                activeMode = mode
            }
            startDate = Date()
        case .pomodoro:
            if !isResuming {
                let duration = pomodoroPhase == .focus
                    ? TimeInterval(AppState.shared.pomodoroDuration * 60)
                    : TimeInterval(AppState.shared.pomodoroBreak * 60)
                guard duration > 0 else { return }
                totalDuration = duration
                accumulatedTime = 0
                hasActiveTimer = true
                activeMode = mode
            }
            startDate = Date()
            endDate = Date().addingTimeInterval(max(0, totalDuration - accumulatedTime))
            if let endDate { AppState.shared.currentTimerState = .pomodoro(end: endDate, phase: pomodoroPhase) }
        }
        isRunning = true
        startTicker()
    }

    func pause() {
        guard isRunning else { return }
        if let startDate { accumulatedTime += Date().timeIntervalSince(startDate) }
        startDate = nil
        isRunning = false
        timer?.cancel()
        AppState.shared.currentTimerState = .idle
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["notch-timer"])
    }

    func reset() {
        isRunning = false
        timer?.cancel()
        startDate = nil
        endDate = nil
        accumulatedTime = 0
        hasActiveTimer = false
        activeMode = nil
        progress = 1.0
        AppState.shared.currentTimerState = .idle
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["notch-timer"])
        switch mode {
        case .countdown: displayTime = formatCountdown(TimeInterval(countdownMinutes * 60 + countdownSeconds))
        case .stopwatch: displayTime = "00:00.0"
        case .pomodoro:  displayTime = formatCountdown(TimeInterval(AppState.shared.pomodoroDuration * 60))
        }
    }

    private func startTicker() {
        timer?.cancel()
        timer = Timer.publish(every: 0.1, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.tick() }
    }

    private func tick() {
        guard let start = startDate else { return }
        let elapsed = accumulatedTime + Date().timeIntervalSince(start)

        switch mode {
        case .countdown:
            let remaining = max(0, totalDuration - elapsed)
            displayTime = formatCountdown(remaining)
            progress = remaining / totalDuration
            if remaining <= 0 { finish() }

        case .stopwatch:
            let total = accumulatedTime + elapsed
            let mins = Int(total) / 60
            let secs = Int(total) % 60
            let tenths = Int((total - Double(Int(total))) * 10)
            displayTime = String(format: "%02d:%02d.%d", mins, secs, tenths)

        case .pomodoro:
            let remaining = max(0, totalDuration - elapsed)
            displayTime = formatCountdown(remaining)
            progress = remaining / totalDuration
            if remaining <= 0 { finishPomodoro() }
        }
    }

    private func finish() {
        isRunning = false
        timer?.cancel()
        startDate = nil
        hasActiveTimer = false
        activeMode = nil
        accumulatedTime = 0
        AppState.shared.currentTimerState = .idle
        sessionHistory.append(TimerSession(kind: .countdown, duration: totalDuration, date: Date()))
    }

    private func finishPomodoro() {
        isRunning = false
        timer?.cancel()
        startDate = nil
        hasActiveTimer = false
        activeMode = nil
        accumulatedTime = 0

        sessionHistory.append(TimerSession(
            kind: pomodoroPhase == .focus ? .pomodoroFocus : .pomodoroBreak,
            duration: totalDuration, date: Date()
        ))

        // Advance phase
        if pomodoroPhase == .focus {
            pomodoroPhase = .shortBreak
            pomodoroRound += 1
        } else {
            pomodoroPhase = .focus
        }
        totalDuration = pomodoroPhase == .focus
            ? TimeInterval(AppState.shared.pomodoroDuration * 60)
            : TimeInterval(AppState.shared.pomodoroBreak * 60)
        displayTime = formatCountdown(totalDuration)
        progress = 1
        AppState.shared.currentTimerState = .idle
    }

    func refreshIdleDisplay() {
        guard !isRunning && !hasActiveTimer else { return }
        switch mode {
        case .countdown:
            displayTime = formatCountdown(TimeInterval(countdownMinutes * 60 + countdownSeconds))
        case .stopwatch:
            displayTime = "00:00.0"
        case .pomodoro:
            displayTime = formatCountdown(TimeInterval(AppState.shared.pomodoroDuration * 60))
        }
    }

    private func formatCountdown(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60
        return String(format: "%02d:%02d", m, s)
    }

    private func scheduleNotification(title: String, body: String, delay: TimeInterval) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        let request = UNNotificationRequest(identifier: "notch-timer", content: content, trigger: trigger)
        center.add(request)
    }
}

struct TimerSession: Identifiable {
    let id = UUID()
    enum Kind { case countdown, stopwatch, pomodoroFocus, pomodoroBreak }
    let kind: Kind
    let duration: TimeInterval
    let date: Date
}

// MARK: - TimersView

struct TimersView: View {
    @StateObject private var vm = TimerViewModel.shared
    @State private var showHistory = false

    var body: some View {
        VStack(spacing: 16) {
            // Mode picker
            Picker("Mode", selection: $vm.mode) {
                ForEach(TimerViewModel.Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .disabled(vm.isRunning)
            .padding(.horizontal, 16)
            .padding(.top, 12)

            // Display
            ZStack {
                if vm.mode != .stopwatch {
                    CircularProgress(progress: vm.progress,
                                     color: vm.mode == .pomodoro && vm.pomodoroPhase == .shortBreak ? .green : .blue)
                        .frame(width: 110, height: 110)
                }

                VStack(spacing: 4) {
                    Text(vm.displayTime)
                        .font(.notch(size: 32, weight: .thin, design: .monospaced))
                        .foregroundStyle(.white)
                        .monospacedDigit()

                    if vm.mode == .pomodoro {
                        Text(vm.pomodoroPhase == .focus ? "Focus" : "Break")
                            .font(.notch(size: 11))
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                        Text("Round \(vm.pomodoroRound)")
                            .font(.notch(size: 11))
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
                    }
                }
            }

            // Countdown configuration
            if vm.mode == .countdown && !vm.isRunning {
                HStack(spacing: 8) {
                    Stepper("", value: $vm.countdownMinutes, in: 0...99)
                        .labelsHidden()
                    Text("\(vm.countdownMinutes)m")
                        .font(.notch(size: 13))
                        .foregroundStyle(.white)
                    Stepper("", value: $vm.countdownSeconds, in: 0...59, step: 5)
                        .labelsHidden()
                    Text("\(vm.countdownSeconds)s")
                        .font(.notch(size: 13))
                        .foregroundStyle(.white)
                }
            }

            // Controls
            HStack(spacing: 20) {
                Button { vm.reset() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.notch(size: 16))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset")

                Button {
                    if vm.isRunning { vm.pause() } else { vm.start() }
                } label: {
                    Image(systemName: vm.isRunning ? "pause.fill" : "play.fill")
                        .font(.notch(size: 20))
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color.blue))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(vm.isRunning ? "Pause" : "Start")

                Button { showHistory.toggle() } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.notch(size: 16))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.1)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Session history")
                .popover(isPresented: $showHistory) {
                    SessionHistoryView(sessions: vm.sessionHistory)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { vm.refreshIdleDisplay() }
        .onChange(of: vm.mode) { _ in vm.refreshIdleDisplay() }
        .onChange(of: vm.countdownMinutes) { _ in vm.refreshIdleDisplay() }
        .onChange(of: vm.countdownSeconds) { _ in vm.refreshIdleDisplay() }
    }
}

// MARK: - CircularProgress

struct CircularProgress: View {
    let progress: Double
    let color: Color

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.1), lineWidth: 6)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.1), value: progress)
        }
    }
}

// MARK: - SessionHistoryView

struct SessionHistoryView: View {
    let sessions: [TimerSession]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Session History")
                .font(.notch(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.top, 10)

            if sessions.isEmpty {
                Text("No sessions yet")
                    .font(.notch(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            } else {
                ForEach(sessions.reversed()) { s in
                    HStack {
                        Image(systemName: sessionIcon(s.kind))
                            .frame(width: 20)
                        Text(formatDuration(s.duration))
                            .font(.notch(size: 12, design: .monospaced))
                        Spacer()
                        Text(s.date, style: .time)
                            .font(.notch(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                }
                .padding(.bottom, 8)
            }
        }
        .frame(minWidth: 220)
    }

    private func sessionIcon(_ kind: TimerSession.Kind) -> String {
        switch kind {
        case .countdown: return "timer"
        case .stopwatch: return "stopwatch"
        case .pomodoroFocus: return "brain.head.profile"
        case .pomodoroBreak: return "cup.and.saucer"
        }
    }

    private func formatDuration(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60
        return String(format: "%d:%02d", m, s)
    }
}
