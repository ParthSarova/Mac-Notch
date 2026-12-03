// NotchView.swift
// Root SwiftUI view: the black pill that collapses / expands into the panel.

import SwiftUI

struct NotchView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var vm = NotchViewModel()
    @ObservedObject private var accessibility = AccessibilitySettings.shared
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    var body: some View {
        let expanded = appState.isExpanded
        let shoulder = expanded ? NotchMetrics.expandedShoulder : NotchMetrics.collapsedShoulder
        let panelShape = NotchShape(
            shoulderRadius: shoulder,
            bottomRadius: expanded ? NotchMetrics.expandedBottomRadius : NotchMetrics.collapsedBottomRadius
        )

        ZStack(alignment: .top) {
            // The collapsed pill grows into a black panel lit by the content's colour,
            // so opening reads as the hardware notch expanding.
            ZStack {
                panelShape
                    .fill(backgroundFill)
                    .opacity(appState.isExpanded ? 0 : 1)

                if appState.isExpanded {
                    PanelGlow(useMaterial: appState.backgroundStyle == .vibrancy)
                        .clipShape(panelShape)
                        .transition(.opacity)
                }

                // Rim light along the lower edge only; the top stays seamless with the screen edge.
                panelShape
                    .stroke(
                        LinearGradient(
                            colors: [
                                .clear,
                                .white.opacity(appState.isExpanded ? 0.04 : 0),
                                .white.opacity(appState.isExpanded ? 0.14 : 0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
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
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint("Opens Mac Notch")
                        .accessibilityAction { vm.toggleExpand() }
                        .transition(.opacity)
                }
            }
            // Keep content inside the body, clear of the shoulder curves.
            .padding(.horizontal, shoulder)
            // Text size and contrast are read when views are built; rebuild on change.
            .id(accessibility.revision)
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
        let settings = AccessibilitySettings.shared
        // With hover-to-open turned off the notch only opens and closes on
        // click, keyboard, or a click outside — never because the pointer moved.
        guard settings.openOnHover else { return }
        hoverWorkItem?.cancel()
        if hovering {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if !AppState.shared.isExpanded {
                    self.expand()
                }
            }
            hoverWorkItem = item
            // User-adjustable delay to avoid accidental expansion while crossing the notch.
            DispatchQueue.main.asyncAfter(deadline: .now() + settings.hoverDelay, execute: item)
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

/// Ambient glow for the open panel. Lives in its own view so playback-position
/// updates only re-evaluate this small view, and only while the panel is open.
private struct PanelGlow: View {
    let useMaterial: Bool
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var media = MediaRemoteService.shared

    private var colors: (Color, Color) {
        if appState.activeTab == .music, media.trackTitle != nil {
            return (media.artworkPalette.primary.color, media.artworkPalette.secondary.color)
        }
        let accent = appState.activeTab.accent
        return (accent, accent)
    }

    var body: some View {
        let (primary, secondary) = colors
        NotchAmbientBackground(primary: primary, secondary: secondary, useMaterial: useMaterial)
            .animation(.easeInOut(duration: 0.6), value: appState.activeTab)
            .animation(.easeInOut(duration: 0.8), value: media.artworkPalette)
    }
}
