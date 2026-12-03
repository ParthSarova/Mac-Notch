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

    private var tint: Color { NotchTab.calendar.accent }

    @ViewBuilder
    private var eventList: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header: weekday and date, like a calendar page.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Date().formatted(.dateTime.weekday(.wide)))
                    .font(.notch(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                Text(Date().formatted(.dateTime.month(.wide).day()))
                    .font(.notch(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer()
                Button { service.refresh() } label: {
                    SecondaryCircleLabel(systemName: "arrow.clockwise", size: 26)
                }
                .buttonStyle(PressableButtonStyle())
                .help("Refresh agenda")
                .accessibilityLabel("Refresh agenda")
            }

            if service.todayEvents.isEmpty {
                NotchEmptyState(
                    systemName: "calendar.badge.checkmark",
                    title: "Nothing on today",
                    message: "Your calendar is clear. Enjoy the free time.",
                    tint: tint
                )
            } else {
                HStack(alignment: .top, spacing: 12) {
                    if let next = service.nextEvent {
                        NextEventBanner(event: next, service: service)
                            .frame(width: 210)
                    }
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(service.todayEvents, id: \.eventIdentifier) { event in
                                EventRow(event: event, service: service, isNext: event.eventIdentifier == service.nextEvent?.eventIdentifier)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }
}

// MARK: - NextEventBanner

struct NextEventBanner: View {
    let event: EKEvent
    let service: CalendarService

    private var tint: Color { NotchTab.calendar.accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                SectionLabel(text: "Up next", tint: tint)
                Text(event.startDate, style: .relative)
                    .font(.notch(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.65)))
            }
            Text(event.title ?? "Event")
                .font(.notch(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
            Text("\(event.startDate, style: .time) – \(event.endDate, style: .time)")
                .font(.notch(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
            Spacer(minLength: 4)
            if let meetingURL = service.meetingURL(for: event) {
                Button {
                    NSWorkspace.shared.open(meetingURL)
                } label: {
                    Label("Join", systemImage: "video.fill")
                        .font(.notch(size: 12, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.white))
                        .shadow(color: tint.opacity(0.5), radius: 8)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("Join meeting")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .notchCard(tint: tint, padding: 14)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - EventRow

struct EventRow: View {
    let event: EKEvent
    let service: CalendarService
    var isNext = false
    @State private var isHovered = false

    var body: some View {
        let calendarColor = Color(event.calendar.cgColor)
        let isPast = event.endDate < Date()
        HStack(alignment: .top, spacing: 10) {
            Text(event.isAllDay ? "All day" : event.startDate.formatted(date: .omitted, time: .shortened))
                .font(.notch(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                .frame(width: 58, alignment: .trailing)
                .padding(.top, 2)

            // Timeline dot in the calendar's colour.
            Circle()
                .fill(calendarColor)
                .frame(width: 8, height: 8)
                .shadow(color: isNext ? calendarColor : .clear, radius: 4)
                .padding(.top, 5)

            VStack(alignment: .leading, spacing: 1) {
                Text(event.title ?? "Event")
                    .font(.notch(size: 12, weight: isNext ? .bold : .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !event.isAllDay {
                    Text(durationText)
                        .font(.notch(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                }
            }

            Spacer(minLength: 4)

            if let meetingURL = service.meetingURL(for: event), !isPast {
                Button {
                    NSWorkspace.shared.open(meetingURL)
                } label: {
                    Image(systemName: "video.fill")
                        .font(.notch(size: 11, weight: .semibold))
                        .foregroundStyle(NotchTab.calendar.accent)
                }
                .buttonStyle(.plain)
                .help("Join meeting")
                .accessibilityLabel("Join meeting")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHovered ? Color.white.opacity(0.07) : Color.clear)
        )
        .onHover { isHovered = $0 }
        .opacity(isPast ? 0.45 : 1)
    }

    private var durationText: String {
        let minutes = Int(event.endDate.timeIntervalSince(event.startDate) / 60)
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min"
    }
}

// MARK: - Shared Permission Views

struct PermissionPromptView: View {
    let icon: String
    let title: String
    let message: String
    let action: () -> Void
    @Environment(\.notchAccent) private var tint

    var body: some View {
        VStack(spacing: 12) {
            NotchEmptyState(systemName: icon, title: title, message: message, tint: tint)
                .frame(maxHeight: 140)
            Button(action: action) {
                Text("Allow Access")
                    .font(.notch(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.white))
                    .shadow(color: tint.opacity(0.5), radius: 8)
            }
            .buttonStyle(PressableButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PermissionDeniedView: View {
    let pane: PermissionManager.SettingsPane

    var body: some View {
        VStack(spacing: 12) {
            NotchEmptyState(
                systemName: "lock.fill",
                title: "Access is turned off",
                message: "Allow Mac Notch in System Settings to use this tab.",
                tint: NotchTab.calendar.accent
            )
            .frame(maxHeight: 140)
            Button {
                PermissionManager.shared.openSystemSettings(for: pane)
            } label: {
                Text("Open System Settings")
                    .font(.notch(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(PressableButtonStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
