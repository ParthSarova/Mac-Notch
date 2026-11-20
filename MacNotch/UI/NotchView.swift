// NotchView.swift
// Root SwiftUI view: the black pill that collapses / expands into the panel.

import SwiftUI

struct NotchView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = NotchViewModel()
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        let expandedCornerRadius: CGFloat = 48
        let collapsedCornerRadius = appState.hasPhysicalNotch ? 10 : vm.cornerRadius
        let cornerRadius = appState.isExpanded ? expandedCornerRadius : collapsedCornerRadius
        let panelShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack(alignment: .top) {
            // Crossfade the black collapsed pill into a dark frosted glass panel.
            ZStack {
                panelShape
                    .fill(backgroundFill)
                    .opacity(appState.isExpanded ? 0 : 1)

                panelShape
                    .fill(.ultraThinMaterial)
                    .opacity(appState.isExpanded ? 1 : 0)

                panelShape
                    .fill(Color.black.opacity(appState.isExpanded ? 0.34 : 0))

                panelShape
                    .fill(
                        LinearGradient(
                            colors: [
                                .white.opacity(appState.isExpanded ? 0.14 : 0),
                                .white.opacity(appState.isExpanded ? 0.045 : 0),
                                .clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                panelShape
                    .stroke(
                        LinearGradient(
                            colors: [
                                .white.opacity(appState.isExpanded ? 0.22 : 0),
                                .white.opacity(appState.isExpanded ? 0.07 : 0),
                                .white.opacity(appState.isExpanded ? 0.025 : 0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .shadow(color: .black.opacity(appState.hasPhysicalNotch ? (appState.isExpanded ? 0.4 : 0) : 0.35), radius: 12, y: 6)
            .animation(
                reduceMotion ? .linear(duration: 0.01) : .easeInOut(duration: 0.36),
                value: appState.isExpanded
            )

            VStack(spacing: 0) {
                if appState.isExpanded {
                    ExpandedView()
                        .environmentObject(appState)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)),
                            removal: .opacity
                        ))
                } else {
                    CollapsedView()
                        .environmentObject(appState)
                        .onTapGesture { vm.toggleExpand() }
                        .transition(.opacity)
                }
            }
            .animation(
                reduceMotion ? .linear(duration: 0.01) : AnimationConstants.expand,
                value: appState.isExpanded
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(panelShape)
        .onHover { hovering in
            vm.handleHover(hovering)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mac Notch")
    }

    private var backgroundFill: some ShapeStyle {
        switch appState.backgroundStyle {
        case .vibrancy:
            return AnyShapeStyle(.ultraThinMaterial)
        case .solidDark:
            return AnyShapeStyle(Color.black)
        case .solidLight:
            return AnyShapeStyle(Color.white)
        case .custom:
            return AnyShapeStyle(Color.black)
        }
    }
}

// MARK: - NotchViewModel
final class NotchViewModel: ObservableObject {
    @Published var cornerRadius: CGFloat = 20

    private var hoverWorkItem: DispatchWorkItem?

    func handleHover(_ hovering: Bool) {
        hoverWorkItem?.cancel()
        if hovering {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if !AppState.shared.isExpanded {
                    self.expand()
                }
            }
            hoverWorkItem = item
            // Brief delay to avoid accidental expansion while crossing the notch.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
        } else {
            // Mouse exited the notch/panel -> collapse after short grace period
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if AppState.shared.isExpanded && !self.pointerIsInsideNotchWindow() {
                    self.collapse()
                }
            }
            hoverWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
        }
    }

    func toggleExpand() {
        if AppState.shared.isExpanded {
            collapse()
        } else {
            expand()
        }
    }

    private func pointerIsInsideNotchWindow() -> Bool {
        let pointer = NSEvent.mouseLocation
        return NSApp.windows.contains { window in
            (window is NotchWindow || window is PillWindow) && window.frame.contains(pointer)
        }
    }

    func expand() {
        hoverWorkItem?.cancel()
        syncWindowFrame(expanded: true)
    }

    func collapse() {
        hoverWorkItem?.cancel()
        syncWindowFrame(expanded: false)
    }

    func syncWindowFrame(expanded: Bool) {
        let name = expanded
            ? Notification.Name("NotchShouldExpand")
            : Notification.Name("NotchShouldCollapse")
        NotificationCenter.default.post(name: name, object: nil)
    }
}
