import AppKit
import Defaults
import Foundation
import Observation
import UserNotifications
import os.log

struct AvailableUpdate: Equatable {
    let version: String
    let releasePage: URL
}

enum UpdateCheckError: LocalizedError {
    case unexpectedResponse(Int)
    case invalidRelease

    var errorDescription: String? {
        switch self {
        case .unexpectedResponse(let status):
            String(localized: "GitHub responded with status \(status).")
        case .invalidRelease:
            String(localized: "The latest release has no usable version.")
        }
    }
}

/// Checks the fork's GitHub Releases once a day. It only points the user at the release page; it
/// never downloads or installs anything, so nothing from the network runs on this Mac.
@MainActor
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()

    private static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/yashmouje/Stasis/releases/latest")
    private static let checkInterval: TimeInterval = 24 * 60 * 60

    private(set) var availableUpdate: AvailableUpdate?
    private(set) var lastError: String?
    private(set) var isChecking = false
    private var scheduleTask: Task<Void, Never>?

    private let logger = Logger(subsystem: "com.yashmouje.stasis", category: "UpdateChecker")

    private var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    private init() {}

    func startDailyChecks() {
        scheduleTask?.cancel()
        scheduleTask = Task { [weak self] in
            for await enabled in Defaults.updates(.checkForUpdatesAutomatically) {
                guard let self else { return }
                guard enabled else { continue }
                await self.runScheduledChecks()
            }
        }
    }

    private func runScheduledChecks() async {
        while Defaults[.checkForUpdatesAutomatically] && !Task.isCancelled {
            let lastCheck = Defaults[.lastUpdateCheck] ?? .distantPast
            let wait = Self.checkInterval - Date().timeIntervalSince(lastCheck)
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
                continue
            }
            await checkNow()
        }
    }

    func checkNow() async {
        guard !isChecking, let url = Self.latestReleaseURL else { return }
        isChecking = true
        defer { isChecking = false }

        do {
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            // GitHub rejects requests without a User-Agent.
            request.setValue("Stasis/\(installedVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            Defaults[.lastUpdateCheck] = Date()

            // No published release yet.
            if status == 404 {
                availableUpdate = nil
                lastError = nil
                return
            }
            guard status == 200 else { throw UpdateCheckError.unexpectedResponse(status) }

            struct Release: Decodable {
                let tag_name: String
                let html_url: URL
                let draft: Bool
                let prerelease: Bool
            }
            let release = try JSONDecoder().decode(Release.self, from: data)
            let version = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
            guard !version.isEmpty else { throw UpdateCheckError.invalidRelease }

            lastError = nil
            guard !release.draft, !release.prerelease, Self.isVersion(version, newerThan: installedVersion)
            else {
                availableUpdate = nil
                return
            }
            let update = AvailableUpdate(version: version, releasePage: release.html_url)
            availableUpdate = update
            logger.info("Update available: \(version)")
            notifyIfNew(update)
        } catch {
            logger.error("Update check failed: \(error)")
            lastError = error.localizedDescription
        }
    }

    func openReleasePage() {
        guard let availableUpdate else { return }
        NSWorkspace.shared.open(availableUpdate.releasePage)
    }

    private func notifyIfNew(_ update: AvailableUpdate) {
        guard Defaults[.lastNotifiedUpdateVersion] != update.version,
            !Defaults[.disableNotifications]
        else { return }
        Defaults[.lastNotifiedUpdateVersion] = update.version

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Stasis \(update.version) Is Available")
        content.body = String(localized: "Open the Stasis menu to view the release.")
        let request = UNNotificationRequest(identifier: "updateAvailable", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { [logger] error in
            if let error {
                logger.error("Failed to deliver update notification: \(error)")
            }
        }
    }

    /// Compares dotted numeric versions; missing components count as zero, so 1.2 equals 1.2.0.
    static func isVersion(_ candidate: String, newerThan installed: String) -> Bool {
        let candidateParts = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let installedParts = installed.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(candidateParts.count, installedParts.count) {
            let candidatePart = index < candidateParts.count ? candidateParts[index] : 0
            let installedPart = index < installedParts.count ? installedParts[index] : 0
            if candidatePart != installedPart { return candidatePart > installedPart }
        }
        return false
    }
}
