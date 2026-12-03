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

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.notch(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.8)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("App Launcher")
                        .font(.notch(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Find and open apps without leaving the notch.")
                        .font(.notch(size: 10))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.55)))
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            // Search
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                TextField("Search apps…", text: $query)
                    .textFieldStyle(.plain)
                    .foregroundStyle(.white)
                    .font(.notch(size: 13))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.top, 10)

            // Running apps strip
            if !apps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Running")
                        .font(.notch(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
                        .padding(.horizontal, 14)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(apps, id: \.processIdentifier) { app in
                                AppIconButton(app: app)
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                }
                .padding(.top, 10)
            }

            HStack {
                Text("Applications")
                    .font(.notch(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.45)))
                Spacer()
                Text("\(filteredApps.count)")
                    .font(.notch(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.35)))
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 2)

            // Keep the full installed-app catalog reachable inside the taller launcher panel.
            ScrollView(.vertical, showsIndicators: false) {
                if filteredApps.isEmpty {
                    Text(query.isEmpty ? "No apps found" : "No matching apps")
                        .font(.notch(size: 12))
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.45)))
                        .frame(maxWidth: .infinity, minHeight: 100)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 12) {
                        ForEach(filteredApps, id: \.self) { url in
                            AppURLIconButton(url: url)
                        }
                    }
                    .padding(12)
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
            VStack(spacing: 4) {
                if let icon = app.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 42, height: 42)
                }
                Text(app.localizedName ?? "")
                    .font(.notch(size: 10))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 24)
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.08 : 1)
        .animation(.spring(response: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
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
            VStack(spacing: 4) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 42, height: 42)
                Text(url.deletingPathExtension().lastPathComponent)
                    .font(.notch(size: 10))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 24)
            }
            .frame(width: 72)
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.08 : 1)
        .animation(.spring(response: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
        .accessibilityLabel(url.deletingPathExtension().lastPathComponent)
    }
}
