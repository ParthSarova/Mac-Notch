// GitHubView.swift
// PR status via GitHub REST API (public, documented).
// Requires a user-provided PAT, stored in macOS Keychain.

import SwiftUI

// MARK: - GitHubService

@MainActor
final class GitHubService: ObservableObject {
    static let shared = GitHubService()

    @Published var pullRequests: [GitHubPR] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private init() {}

    func fetch() async {
        let token = AppState.shared.githubToken
        let repos = AppState.shared.githubRepos
        guard !token.isEmpty, !repos.isEmpty else {
            errorMessage = "Configure a GitHub token and repos in Settings."
            return
        }

        isLoading = true
        errorMessage = nil
        var allPRs: [GitHubPR] = []

        for repo in repos {
            guard isValidRepository(repo) else {
                errorMessage = "Invalid repository name. Use owner/repo."
                continue
            }
            let urlStr = "https://api.github.com/repos/\(repo)/pulls?state=open&per_page=10"
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")

            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard let response = response as? HTTPURLResponse,
                      response.url?.host == "api.github.com",
                      (200..<300).contains(response.statusCode) else {
                    errorMessage = "GitHub returned an unexpected response for \(repo)."
                    continue
                }
                let prs = try JSONDecoder().decode([GitHubPR].self, from: data)
                allPRs += prs.map { var pr = $0; pr.repoName = repo; return pr }
            } catch {
                errorMessage = "Failed to fetch \(repo): \(error.localizedDescription)"
            }
        }

        pullRequests = allPRs.sorted { $0.updatedAt > $1.updatedAt }
        isLoading = false
    }

    private func isValidRepository(_ value: String) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
        return parts.allSatisfy { part in
            !part.isEmpty && part.count <= 100 &&
            part.first.map { $0.isLetter || $0.isNumber } == true &&
            part.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }
}

struct GitHubPR: Codable, Identifiable {
    let id: Int
    let number: Int
    let title: String
    let htmlUrl: String
    let updatedAt: Date
    let user: GitHubUser
    var repoName: String = ""
    var isDraft: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, number, title
        case htmlUrl = "html_url"
        case updatedAt = "updated_at"
        case user
        case isDraft = "draft"
    }
}

struct GitHubUser: Codable {
    let login: String
    let avatarUrl: String
    enum CodingKeys: String, CodingKey {
        case login
        case avatarUrl = "avatar_url"
    }
}

// MARK: - GitHubView

struct GitHubView: View {
    @StateObject private var service = GitHubService.shared
    @EnvironmentObject var appState: AppState
    @State private var showConfig = false

    private var tint: Color { NotchTab.github.accent }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                IconBadge(systemName: "arrow.triangle.pull", tint: tint)
                Text("Pull Requests")
                    .font(.notch(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                if !service.pullRequests.isEmpty {
                    Text("\(service.pullRequests.count)")
                        .font(.notch(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(Capsule().fill(tint.opacity(0.16)))
                        .accessibilityLabel("\(service.pullRequests.count) open")
                }
                Spacer()
                Button {
                    Task { await service.fetch() }
                } label: {
                    SecondaryCircleLabel(systemName: "arrow.clockwise", size: 28)
                }
                .buttonStyle(PressableButtonStyle())
                .help("Refresh pull requests")
                .accessibilityLabel("Refresh pull requests")

                Button {
                    showConfig.toggle()
                } label: {
                    SecondaryCircleLabel(systemName: "gearshape.fill", size: 28)
                }
                .buttonStyle(PressableButtonStyle())
                .help("GitHub settings")
                .accessibilityLabel("GitHub settings")
                .popover(isPresented: $showConfig) {
                    GitHubConfigView()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            Group {
                if !appState.githubEnabled {
                    NotchEmptyState(
                        systemName: "arrow.triangle.pull",
                        title: "GitHub is off",
                        message: "Turn it on in Settings, then add a token and repositories with the gear button.",
                        tint: tint
                    )
                } else if service.isLoading && service.pullRequests.isEmpty {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = service.errorMessage {
                    NotchEmptyState(systemName: "exclamationmark.triangle.fill", title: "Couldn’t load pull requests", message: err, tint: NotchTab.calendar.accent)
                } else if service.pullRequests.isEmpty {
                    NotchEmptyState(systemName: "checkmark.seal.fill", title: "No open pull requests", message: "You’re all caught up.", tint: NotchTab.system.accent)
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 6) {
                            ForEach(service.pullRequests) { pr in
                                PRRow(pr: pr)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if appState.githubEnabled { Task { await service.fetch() } }
        }
        .onDisappear { showConfig = false }
    }
}

struct PRRow: View {
    let pr: GitHubPR
    @State private var isHovered = false

    var body: some View {
        Button {
            if let url = URL(string: pr.htmlUrl) { NSWorkspace.shared.open(url) }
        } label: {
            HStack(spacing: 8) {
                // PR number
                Text("#\(pr.number)")
                    .font(.notch(size: 11, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(NotchTab.github.accent)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(Capsule().fill(NotchTab.github.accent.opacity(0.16)))

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        if pr.isDraft {
                            Text("Draft").font(.notch(size: 9)).foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Capsule().fill(Color.white.opacity(0.1)))
                        }
                        Text(pr.title)
                            .font(.notch(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    HStack(spacing: 4) {
                        Text(pr.repoName).font(.notch(size: 10)).foregroundStyle(.white.opacity(notchTextOpacity(0.35)))
                        Text("·").foregroundStyle(.white.opacity(notchTextOpacity(0.2)))
                        Text("@\(pr.user.login)").font(.notch(size: 10)).foregroundStyle(.white.opacity(notchTextOpacity(0.35)))
                    }
                }

                Spacer()

                Image(systemName: "arrow.up.right")
                    .font(.notch(size: 10))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(isHovered ? 0.1 : 0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(0.07), lineWidth: 0.7)
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(pr.isDraft ? "Draft " : "")pull request \(pr.number): \(pr.title), \(pr.repoName), by \(pr.user.login)")
        .accessibilityHint("Opens on GitHub")
    }
}

struct GitHubConfigView: View {
    @EnvironmentObject var appState: AppState
    @State private var tokenInput = ""
    @State private var repoInput = ""
    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("GitHub Configuration")
                .font(.notch(size: 13, weight: .semibold))
                .padding(.top, 12)

            Text("Personal Access Token (read:org + repo scopes)")
                .font(.notch(size: 11))
                .foregroundStyle(.secondary)
            SecureField("ghp_…", text: $tokenInput)
                .textFieldStyle(.roundedBorder)
                .onAppear { tokenInput = appState.githubToken }

            Text("Repositories (one per line: owner/repo)")
                .font(.notch(size: 11))
                .foregroundStyle(.secondary)
            TextEditor(text: $repoInput)
                .font(.notch(size: 12))
                .frame(height: 80)
                .border(Color.secondary.opacity(0.3))
                .onAppear { repoInput = appState.githubRepos.joined(separator: "\n") }

            Text("Token is stored in your macOS Keychain and sent only to api.github.com when you fetch PRs.")
                .font(.notch(size: 10))
                .foregroundStyle(.secondary)
            if let message = saveError ?? appState.githubTokenStorageError {
                Text(message)
                    .font(.notch(size: 10))
                    .foregroundStyle(.red)
            }

            Button("Save") {
                let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                guard appState.storeGitHubToken(token) else {
                    saveError = appState.githubTokenStorageError
                    return
                }
                appState.githubRepos = repoInput.components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                appState.save()
                saveError = nil
                Task { await GitHubService.shared.fetch() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .frame(width: 280)
    }
}
