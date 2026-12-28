import Foundation
import AppKit

/// Checks GitHub for a newer published release of iOS Build Assistant so users
/// can always download the latest build. Read-only public endpoint; no token.
struct AppUpdateInfo: Equatable {
    let version: String
    let tag: String
    let releaseURL: URL
    let downloadURL: URL?
    let notes: String
    let publishedAt: Date?

    var isNewerThanCurrent: Bool {
        UpdateChecker.isVersion(version, newerThan: UpdateChecker.effectiveCurrentVersion)
    }
}

enum UpdateChecker {
    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.0.0"
    }
    static var currentBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0"
    }
    /// Test hook so the update flow can be exercised while already running the
    /// latest build. Set the `debug.simulateVersion` default or the
    /// IOS_BUILD_ASSISTANT_SIMULATE_VERSION environment variable to an older
    /// marketing version (for example 0.17.0). Never set in normal use.
    static let simulateVersionKey = "debug.simulateVersion"
    static var simulatedVersion: String? {
        if let env = ProcessInfo.processInfo.environment["IOS_BUILD_ASSISTANT_SIMULATE_VERSION"]?.trimmingCharacters(in: .whitespacesAndNewlines), !env.isEmpty {
            return env
        }
        if let value = UserDefaults.standard.string(forKey: simulateVersionKey)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
            return value
        }
        return nil
    }
    static var effectiveCurrentVersion: String { simulatedVersion ?? currentVersion }
    static var effectiveCurrentBuild: String { simulatedVersion == nil ? currentBuild : "test" }
    static let repository = "jphermans/ios-build-assistant"
    /// Timestamp of the last successful update check (throttles automatic checks).
    static let lastCheckKey = "update.lastCheck.v1"
    static let automaticCheckInterval: TimeInterval = 24 * 60 * 60

    static var lastCheck: Date? {
        guard let raw = SettingsDatabase.string(forKey: lastCheckKey), let interval = TimeInterval(raw) else { return nil }
        return Date(timeIntervalSince1970: interval)
    }

    static func recordCheck(at date: Date = Date()) {
        SettingsDatabase.set(String(date.timeIntervalSince1970), forKey: lastCheckKey)
    }

    static func autoCheckIsDue(now: Date = Date()) -> Bool {
        guard let last = lastCheck else { return true }
        return now.timeIntervalSince(last) >= automaticCheckInterval
    }
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!

    /// Compares dotted numeric marketing versions (0.17.0 > 0.16.2). Missing
    /// components count as zero; non-numeric suffixes are ignored.
    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let lhs = numericComponents(candidate)
        let rhs = numericComponents(current)
        for index in 0..<max(lhs.count, rhs.count) {
            let a = index < lhs.count ? lhs[index] : 0
            let b = index < rhs.count ? rhs[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    static func numericComponents(_ version: String) -> [Int] {
        version.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(separator: "-").first.map(String.init)?
            .split(separator: ".").map { part in
                Int(part.prefix { $0.isNumber }) ?? 0
            } ?? []
    }

    static func parseRelease(data: Data) throws -> AppUpdateInfo {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = object["tag_name"] as? String,
              let html = object["html_url"] as? String,
              let releaseURL = URL(string: html) else {
            throw UpdateError.invalidResponse
        }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let assets = object["assets"] as? [[String: Any]] ?? []
        let dmg = assets.first(where: { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true })
        let downloadURL = (dmg?["browser_download_url"] as? String).flatMap(URL.init(string:))
        let notes = object["body"] as? String ?? ""
        let publishedAt = (object["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return AppUpdateInfo(version: version, tag: tag, releaseURL: releaseURL, downloadURL: downloadURL, notes: notes, publishedAt: publishedAt)
    }

    /// Fetches the latest published release. Throws on network / decoding errors.
    static func latestRelease(session: URLSession = .shared) async throws -> AppUpdateInfo {
        var request = URLRequest(url: latestReleaseAPI)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("iOS-Build-Assistant/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 12
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw UpdateError.http((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return try parseRelease(data: data)
    }

    /// Opens the DMG download when available, otherwise the GitHub release page.
    @MainActor static func open(_ info: AppUpdateInfo) {
        NSWorkspace.shared.open(info.downloadURL ?? info.releaseURL)
    }

    /// Menu action: checks, then shows an alert with a Download button when a
    /// newer version exists, a confirmation when current, or a calm error.
    @MainActor static func interactiveCheck() async {
        do {
            let info = try await latestRelease()
            let alert = NSAlert()
            if info.isNewerThanCurrent {
                alert.messageText = "iOS Build Assistant \(info.version) is available"
                let current = effectiveCurrentVersion
                let simulated = simulatedVersion != nil ? " (simulated for testing)" : ""
                alert.informativeText = "You have version \(current)\(simulated) (build \(effectiveCurrentBuild)). Download the latest version to get the newest features and fixes. Updating replaces only the app — your protected token file (ai-tokens.json), projects and settings in Application Support are never deleted."
                alert.addButton(withTitle: "Download Update")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn {
                    open(info)
                }
            } else {
                alert.messageText = "You're up to date"
                alert.informativeText = "iOS Build Assistant \(effectiveCurrentVersion)\(simulatedVersion != nil ? " (simulated for testing)" : "") (build \(effectiveCurrentBuild)) is the latest version."
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't check for updates"
            alert.informativeText = "\(error.localizedDescription) You can check for the latest release at github.com/\(repository)/releases/latest."
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }
}

enum UpdateError: LocalizedError {
    case invalidResponse
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "The update server returned an unexpected response."
        case .http(let code): return "The update server returned HTTP \(code)."
        }
    }
}
