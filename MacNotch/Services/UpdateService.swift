// UpdateService.swift
// Checks GitHub for newer commits on main and rebuilds the app from its source folder.
//
// Mac Notch is distributed as source: build_and_run.sh stamps the build with the
// commit it was built from (MNSourceCommit) and the clone it lives in
// (MNSourceDirectory). The check compares that commit with main on GitHub; the
// install pulls main into that clone and runs build_and_run.sh, which swaps in
// the new app and relaunches it.

import AppKit
import Combine
import Foundation
@preconcurrency import UserNotifications

@MainActor
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(newCommits: Int)
        case installing
        case failed(String)
        /// Built from Xcode or outside a git clone, so there is nothing to compare or rebuild.
        case unsupported
    }

    static let repository = "ParthSarova/Mac-Notch"
    static let branch = "main"
    private static let repositoryURL = "https://github.com/\(repository).git"
    private static let automaticCheckInterval: TimeInterval = 12 * 60 * 60
    private static let minimumAutomaticCheckSpacing: TimeInterval = 6 * 60 * 60

    @Published private(set) var status: Status = .idle
    @Published var automaticChecksEnabled: Bool {
        didSet {
            defaults.set(automaticChecksEnabled, forKey: Keys.automaticChecks)
            scheduleAutomaticChecks()
        }
    }

    let sourceCommit: String?
    let sourceDirectory: URL?
    private let sourceIsDirty: Bool
    private let defaults = UserDefaults.standard
    private var checkTimer: Timer?

    private enum Keys {
        static let automaticChecks = "updates.automaticChecks"
        static let lastCheck = "updates.lastCheck"
        static let notifiedCommit = "updates.notifiedCommit"
    }

    var logFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MacNotch/update.log")
    }

    var shortCommit: String? { sourceCommit.map { String($0.prefix(7)) } }

    private init() {
        let info = Bundle.main.infoDictionary ?? [:]
        let commit = (info["MNSourceCommit"] as? String)?.trimmingCharacters(in: .whitespaces)
        sourceCommit = (commit?.count == 40) ? commit : nil
        sourceDirectory = (info["MNSourceDirectory"] as? String).map { URL(fileURLWithPath: $0, isDirectory: true) }
        sourceIsDirty = info["MNSourceDirty"] as? Bool ?? false
        automaticChecksEnabled = defaults.object(forKey: Keys.automaticChecks) as? Bool ?? true
        if sourceCommit == nil { status = .unsupported }
    }

    // MARK: - Scheduling

    /// Starts background checks: shortly after launch, then twice a day.
    func start() {
        scheduleAutomaticChecks()
        guard automaticChecksEnabled else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.checkIfDue()
        }
    }

    private func scheduleAutomaticChecks() {
        checkTimer?.invalidate()
        checkTimer = nil
        guard automaticChecksEnabled, sourceCommit != nil else { return }
        let timer = Timer(timeInterval: Self.automaticCheckInterval, repeats: true) { _ in
            Task { @MainActor in UpdateService.shared.checkIfDue() }
        }
        // A generous tolerance lets macOS fold this into other wakeups.
        timer.tolerance = 60 * 60
        RunLoop.main.add(timer, forMode: .common)
        checkTimer = timer
    }

    private func checkIfDue() {
        guard automaticChecksEnabled else { return }
        let lastCheck = defaults.object(forKey: Keys.lastCheck) as? Date ?? .distantPast
        guard Date().timeIntervalSince(lastCheck) >= Self.minimumAutomaticCheckSpacing else { return }
        check(userInitiated: false)
    }

    // MARK: - Check

    func check(userInitiated: Bool) {
        guard let sourceCommit else {
            status = .unsupported
            return
        }
        switch status {
        case .checking, .installing: return
        default: break
        }
        status = .checking
        Task {
            let result = await Self.newCommitCount(since: sourceCommit)
            defaults.set(Date(), forKey: Keys.lastCheck)
            switch result {
            case .success(let count) where count > 0:
                status = .available(newCommits: count)
                notifyIfNeeded(newCommits: count, userInitiated: userInitiated)
            case .success:
                status = .upToDate
            case .failure(let error):
                status = userInitiated ? .failed(error.localizedDescription) : .idle
            }
        }
    }

    private struct CompareResponse: Decodable {
        let status: String
        let aheadBy: Int

        enum CodingKeys: String, CodingKey {
            case status
            case aheadBy = "ahead_by"
        }
    }

    private struct UpdateCheckError: LocalizedError {
        let errorDescription: String?
    }

    /// How many commits main on GitHub has that this build does not.
    private static func newCommitCount(since commit: String) async -> Result<Int, Error> {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/compare/\(commit)...\(branch)") else {
            return .failure(UpdateCheckError(errorDescription: "Invalid update URL."))
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MacNotch-UpdateCheck", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure(UpdateCheckError(errorDescription: "No response from GitHub."))
            }
            switch http.statusCode {
            case 200:
                let comparison = try JSONDecoder().decode(CompareResponse.self, from: data)
                // "ahead"/"diverged": main has commits this build lacks.
                return .success(comparison.status == "identical" || comparison.status == "behind" ? 0 : comparison.aheadBy)
            case 404:
                // The build's commit isn't on GitHub (local, unpushed work): nothing to offer.
                return .success(0)
            case 403, 429:
                return .failure(UpdateCheckError(errorDescription: "GitHub rate limit reached. Try again later."))
            default:
                return .failure(UpdateCheckError(errorDescription: "GitHub returned HTTP \(http.statusCode)."))
            }
        } catch {
            return .failure(error)
        }
    }

    private func notifyIfNeeded(newCommits: Int, userInitiated: Bool) {
        guard !userInitiated else { return }
        // Notify once per build, not on every check.
        guard defaults.string(forKey: Keys.notifiedCommit) != sourceCommit else { return }
        defaults.set(sourceCommit, forKey: Keys.notifiedCommit)

        let content = UNMutableNotificationContent()
        content.title = "Mac Notch update available"
        content.body = newCommits == 1
            ? "1 new change is ready. Choose Install Update from the Mac Notch menu bar icon."
            : "\(newCommits) new changes are ready. Choose Install Update from the Mac Notch menu bar icon."
        let request = UNNotificationRequest(identifier: "macnotch-update", content: content, trigger: nil)
        let center = UNUserNotificationCenter.current()
        // Asks for permission only the first time there is actually something to announce.
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            center.add(request)
        }
    }

    // MARK: - Install

    var canInstall: Bool {
        guard let directory = sourceDirectory else { return false }
        let fileManager = FileManager.default
        return fileManager.isExecutableFile(atPath: directory.appendingPathComponent("build_and_run.sh").path)
            && fileManager.fileExists(atPath: directory.appendingPathComponent(".git").path)
    }

    /// Pulls main into the source folder and rebuilds. On success the build
    /// script quits this app and opens the new one.
    func install() {
        guard let directory = sourceDirectory, canInstall else {
            status = .failed("The source folder this app was built from could not be found. Pull and run build_and_run.sh manually.")
            return
        }
        guard status != .installing else { return }

        if sourceIsDirty {
            let alert = NSAlert()
            alert.messageText = "Install update?"
            alert.informativeText = "This build was made from a folder with uncommitted changes. The update only installs if Git can merge it without touching those changes."
            alert.addButton(withTitle: "Install")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }

        let logURL = logFileURL
        try? FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        guard let logHandle = try? FileHandle(forWritingTo: logURL) else {
            status = .failed("Could not write the update log.")
            return
        }

        // Fetch from the official repository explicitly so the update works
        // regardless of how the user's remotes are named. --ff-only refuses to
        // merge over local commits instead of creating a merge.
        let script = """
        set -e
        cd "$1"
        echo "== Updating Mac Notch in $1 at $(date)"
        git pull --ff-only "$2" "$3"
        ./build_and_run.sh
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", script, "macnotch-update", directory.path, Self.repositoryURL, Self.branch]
        process.currentDirectoryURL = directory
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        process.standardOutput = logHandle
        process.standardError = logHandle
        // Runs only if the build failed: on success build_and_run.sh quits this app first.
        process.terminationHandler = { finished in
            try? logHandle.close()
            let exitCode = finished.terminationStatus
            Task { @MainActor in
                guard exitCode != 0 else { return }
                UpdateService.shared.status = .failed("Update failed (exit \(exitCode)). See ~/Library/Logs/MacNotch/update.log.")
            }
        }

        do {
            status = .installing
            try process.run()
        } catch {
            try? logHandle.close()
            status = .failed("Could not start the update: \(error.localizedDescription)")
        }
    }

    func revealLog() {
        NSWorkspace.shared.activateFileViewerSelecting([logFileURL])
    }
}
