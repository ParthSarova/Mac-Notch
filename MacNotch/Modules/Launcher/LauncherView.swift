// LauncherView.swift
// App launcher with pinned apps, recent apps, quick search.

import SwiftUI
import AppKit

struct LauncherView: View {
    @State private var query = ""
    @State private var apps: [NSRunningApplication] = []
    @State private var installedApps: [URL] = []

    private var filteredApps: [URL] {
        if query.isEmpty { return installedApps }
        return installedApps.filter {
            ($0.deletingPathExtension().lastPathComponent).lowercased().contains(query.lowercased())
        }
    }

    private var tint: Color { NotchTab.launcher.accent }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.notch(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                TextField("Search apps", text: $query)
                    .textFieldStyle(.plain)
                    .foregroundStyle(.white)
                    .font(.notch(size: 13))
                Text("\(filteredApps.count)")
                    .font(.notch(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(tint.opacity(0.16)))
                    .accessibilityLabel("\(filteredApps.count) apps")
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 0.8))
            .padding(.horizontal, 16)
            .padding(.top, 6)

            if !apps.isEmpty && query.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Running", tint: tint)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(apps, id: \.processIdentifier) { app in
                                AppIconButton(app: app)
                            }
                        }
                    }
                }
                .notchCard(tint: tint, padding: 10)
                .padding(.horizontal, 16)
            }

            ScrollView(.vertical, showsIndicators: false) {
                if filteredApps.isEmpty {
                    NotchEmptyState(
                        systemName: "magnifyingglass",
                        title: query.isEmpty ? "No apps found" : "No matching apps",
                        tint: tint
                    )
                    .frame(minHeight: 140)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 8)], spacing: 8) {
                        ForEach(filteredApps, id: \.self) { url in
                            AppURLIconButton(url: url)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            apps = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.localizedName != nil }
            loadInstalledApps()
        }
    }

    private func loadInstalledApps() {
        let fm = FileManager.default
        let dirs = ["/Applications", "/System/Applications",
                    NSHomeDirectory() + "/Applications"]
        var urls: [URL] = []
        for dir in dirs {
            let dirURL = URL(fileURLWithPath: dir)
            let contents = (try? fm.contentsOfDirectory(at: dirURL,
                includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            urls += contents.filter { $0.pathExtension == "app" }
        }
        installedApps = urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

struct AppIconButton: View {
    let app: NSRunningApplication
    @State private var isHovered = false

    var body: some View {
        Button {
            app.activate(options: .activateIgnoringOtherApps)
        } label: {
            if let icon = app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 34, height: 34)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.white.opacity(isHovered ? 0.12 : 0))
                    )
            }
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.08 : 1)
        .animation(.spring(response: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
        .help(app.localizedName ?? "App")
        .accessibilityLabel(app.localizedName ?? "App")
    }
}

struct AppURLIconButton: View {
    let url: URL
    @State private var isHovered = false
    private let icon: NSImage

    init(url: URL) {
        self.url = url
        self.icon = NSWorkspace.shared.icon(forFile: url.path)
    }

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            VStack(spacing: 5) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 42, height: 42)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.notch(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.8)))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 26, alignment: .top)
            }
            .frame(width: 78)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.1 : 0))
            )
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.04 : 1)
        .animation(.spring(response: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityLabel(url.deletingPathExtension().lastPathComponent)
    }
}
