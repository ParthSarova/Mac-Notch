// CalendarView.swift
// Today's agenda, next-event glance, meeting link join, event capture.

import SwiftUI
import EventKit

// MARK: - CalendarService

@MainActor
final class CalendarService: ObservableObject {
    static let shared = CalendarService()

    private let store = EKEventStore()
    @Published var todayEvents: [EKEvent] = []
    @Published var permissionStatus: EKAuthorizationStatus = .notDetermined

    private init() {
        refresh()
    }

    func requestPermission() async {
        _ = await PermissionManager.shared.requestCalendar()
        refresh()
    }

    func refresh() {
        if #available(macOS 14.0, *) {
            permissionStatus = EKEventStore.authorizationStatus(for: .event)
        } else {
            permissionStatus = EKEventStore.authorizationStatus(for: .event)
        }
        guard permissionStatus == .authorized || permissionStatus == .fullAccess else { return }

        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let end = cal.date(byAdding: .day, value: 1, to: start)!
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        todayEvents = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
    }

    var nextEvent: EKEvent? {
        todayEvents.first { $0.startDate > Date() }
    }

    /// Extracts a meeting URL from event notes/url
    func meetingURL(for event: EKEvent) -> URL? {
        let text = (event.notes ?? "") + " " + (event.url?.absoluteString ?? "")
        let patterns = ["https://meet.google.com/", "https://zoom.us/j/", "https://teams.microsoft.com/"]
        for pattern in patterns {
            if let range = text.range(of: pattern + "[^\\s]+", options: .regularExpression),
               let url = URL(string: String(text[range])) {
                return url
            }
        }
        return event.url
    }
}

// MARK: - CalendarView

struct CalendarView: View {
    @StateObject private var service = CalendarService.shared
    @State private var selectedEvent: EKEvent?

    var body: some View {
        Group {
            switch service.permissionStatus {
            case .authorized, .fullAccess:
                eventList
            case .notDetermined:
                PermissionPromptView(
                    icon: "calendar",
                    title: "Calendar Access",
                    message: "Mac Notch needs Calendar access to show your agenda.",
                    action: { Task { await service.requestPermission() } }
                )
            default:
                PermissionDeniedView(pane: .calendar)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var eventList: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text(Date(), style: .date)
                    .font(.notch(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button { service.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.notch(size: 12))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                }
                .buttonStyle(.plain)
                .help("Refresh agenda")
                .accessibilityLabel("Refresh agenda")
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            // Next event banner
            if let next = service.nextEvent {
                NextEventBanner(event: next, service: service)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
            }

            // Event list
            if service.todayEvents.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.notch(size: 36))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.2)))
                    Text("No events today")
                        .font(.notch(size: 13))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
                }
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(service.todayEvents, id: \.eventIdentifier) { event in
                            EventRow(event: event, service: service)
                        }
                    }
                    .padding(10)
                }
            }
        }
    }
}

// MARK: - NextEventBanner

struct NextEventBanner: View {
    let event: EKEvent
    let service: CalendarService

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Next: \(event.title ?? "Event")")
                    .font(.notch(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Text(event.startDate, style: .relative)
                    .font(.notch(size: 11))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
            }
            Spacer()
            if let meetingURL = service.meetingURL(for: event) {
                Button("Join") {
                    NSWorkspace.shared.open(meetingURL)
                }
                .font(.notch(size: 11, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.green))
                .buttonStyle(.plain)
                .accessibilityLabel("Join meeting")
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.blue.opacity(0.2))
        )
    }
}

// MARK: - EventRow

struct EventRow: View {
    let event: EKEvent
    let service: CalendarService
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 10) {
            // Calendar color strip
            RoundedRectangle(cornerRadius: 2)
                .fill(Color(event.calendar.cgColor))
                .frame(width: 4, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.title ?? "Event")
                    .font(.notch(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(event.startDate, style: .time) – \(event.endDate, style: .time)")
                    .font(.notch(size: 11))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
            }

            Spacer()

            if let meetingURL = service.meetingURL(for: event) {
                Button {
                    NSWorkspace.shared.open(meetingURL)
                } label: {
                    Image(systemName: "video.fill")
                        .font(.notch(size: 12))
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
                .help("Join meeting")
                .accessibilityLabel("Join meeting")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.08) : Color.clear)
        )
        .onHover { isHovered = $0 }
        .opacity(event.endDate < Date() ? 0.5 : 1)
    }
}

// MARK: - Shared Permission Views

struct PermissionPromptView: View {
    let icon: String
    let title: String
    let message: String
    let action: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.notch(size: 36))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
            Text(title)
                .font(.notch(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.notch(size: 12))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            Button("Grant Access", action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PermissionDeniedView: View {
    let pane: PermissionManager.SettingsPane

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.slash")
                .font(.notch(size: 36))
                .foregroundStyle(.red.opacity(0.6))
            Text("Permission Denied")
                .font(.notch(size: 14, weight: .semibold))
                .foregroundStyle(.white)
            Text("Please grant access in System Settings.")
                .font(.notch(size: 12))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
            Button("Open System Settings") {
                PermissionManager.shared.openSystemSettings(for: pane)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
