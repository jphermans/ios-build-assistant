import Foundation

// MARK: - Models

struct GitHubIdentity: Equatable {
    let login: String
    let name: String?
    let organizations: [String]

    var accounts: [GitHubAccount] {
        [GitHubAccount(login: login, isOrganization: false)] +
        organizations.map { GitHubAccount(login: $0, isOrganization: true) }
    }
}

struct GitHubAccount: Identifiable, Equatable, Hashable {
    let login: String
    let isOrganization: Bool
    var id: String { login.lowercased() }
    var label: String { isOrganization ? "\(login) (organization)" : "\(login) (personal)" }
}

struct GitHubRepo: Equatable {
    let owner: String
    let name: String
    let htmlURL: String
    let cloneURL: String
    let isPrivate: Bool
    let created: Bool
    var fullName: String { "\(owner)/\(name)" }
}

struct GitHubRepoRef: Equatable {
    let owner: String
    let repo: String
    var fullName: String { "\(owner)/\(repo)" }

    init?(fullName: String) {
        let parts = fullName.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count == 2 else { return nil }
        let owner = String(parts[0])
        let repo = String(parts[1])
        guard GitHubPublisher.isSafePathComponent(owner), GitHubPublisher.isSafePathComponent(repo) else { return nil }
        self.owner = owner
        self.repo = repo
    }

    init(owner: String, repo: String) {
        self.owner = owner
        self.repo = repo
    }
}

struct GitHubRepoRequest: Equatable {
    var name: String
    var description: String
    var isPrivate: Bool
    var owner: String?

    func payload() -> [String: Any] {
        [
            "name": name,
            "description": description,
            "private": isPrivate,
            "auto_init": false,
        ]
    }
}

struct GitHubProjectInfo: Equatable {
    var appName: String
    var bundleID: String
    var minimum: String
    var capabilities: [String]
    var packages: [SwiftPackageDependency]
    var summary: String
    var organization: String
    var devices: ProjectDeviceSupport
}

struct GitHubPublishResult: Equatable {
    let repository: GitHubRepo
    let branch: String
    let committed: Bool
    let commitMessage: String?
}

struct GitHubPullResult: Equatable {
    let folder: URL
    let cloned: Bool
    let branch: String
    let output: String
}

enum GitHubPublishError: LocalizedError, Equatable {
    case missingToken
    case invalidToken
    case missingScope(String)
    case repositoryUnavailable(String)
    case repositoryExists(String)
    case validation(String)
    case api(status: Int, message: String)
    case git(String)
    case local(String)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "A GitHub Personal Access Token is required. Create a classic token with repo scope (or public_repo for public repositories) at https://github.com/settings/tokens and save it here."
        case .invalidToken:
            return "The GitHub token is invalid or expired (HTTP 401). Create a new classic token with repo scope at https://github.com/settings/tokens and save it again."
        case .missingScope(let operation):
            return "The GitHub token lacks permission for \(operation). Use a classic Personal Access Token with repo scope (or public_repo for public repositories only), or a fine-grained token with access to the target repository and Contents: Read and write (plus Administration: Read and write to create repositories). Create or update it at https://github.com/settings/tokens, then save it in Push to GitHub."
        case .repositoryUnavailable(let repository):
            return "GitHub could not access repository \(repository). Either it does not exist, or it is private and the saved token cannot see it. If the repository already exists, grant the token access to it (classic PAT: repo scope; fine-grained PAT: select this repository and allow Contents: Read and write, plus Administration: Read and write for pushes and repository creation). Otherwise check the owner and repository name, or choose a different repository name."
        case .repositoryExists:
            return "A GitHub repository with that name already exists in this account. Choose another name or enable using the existing repository."
        case .validation(let message):
            return message
        case .api(let status, let message):
            return "GitHub request failed (HTTP \(status)): \(message)"
        case .git(let message):
            return "Git operation failed: \(message)"
        case .local(let message):
            return message
        }
    }
}

// MARK: - Publisher

/// Local Git + GitHub REST API publisher. Uses the existing `mcp.github` token
/// from the SQLite tokens table and never stores credentials in git remotes,
/// `.git/config`, project files, drafts or logs.
struct GitHubRepositoryReference: Equatable {
    let owner: String
    let repo: String
    let branch: String
}

final class GitHubPublisher {
    let session: URLSession
    let apiBaseURL: String
    private let fileManager = FileManager.default

    static let tokenAccount = "mcp.github"
    static let apiBase = "https://api.github.com"
    static let linkedReposKey = "github.linkedRepos.v1"

    static let requiredGitignoreEntries: [String] = [
        "build/",
        ".build/",
        "DerivedData/",
        "*.ipa",
        "*.xcarchive",
        ".DS_Store",
        "xcuserdata/",
        ".iosbuildassistant/",
        ".iosbuildassistant-backups/",
        ".swiftpm/",
    ]

    init(session: URLSession = .shared, apiBaseURL: String = GitHubPublisher.apiBase) {
        self.session = session
        self.apiBaseURL = apiBaseURL
    }

    // MARK: Token storage (SQLite tokens table)

    static func storedToken() -> String? {
        let value = SettingsDatabase.token(account: tokenAccount)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    static func maskedStoredToken() -> String? {
        guard let token = storedToken(), let suffix = AITokenStore.fingerprint(token) else { return nil }
        return "••••\(suffix)"
    }

    @discardableResult
    static func saveToken(_ token: String) -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return false }
        return SettingsDatabase.saveToken(trimmed, account: tokenAccount)
    }

    static func clearToken() {
        SettingsDatabase.deleteToken(account: tokenAccount)
    }

    static func redact(_ text: String, token: String?) -> String {
        var safe = text
        if let token, !token.isEmpty {
            safe = safe.replacingOccurrences(of: token, with: "***")
        }
        if let regex = try? NSRegularExpression(pattern: #"(?i)(authorization\s*:\s*)[^\r\n]+"#) {
            safe = regex.stringByReplacingMatches(in: safe, range: NSRange(safe.startIndex..., in: safe), withTemplate: "$1***")
        }
        if let regex = try? NSRegularExpression(pattern: #"https://[^/\s@]+@github\.com"#) {
            safe = regex.stringByReplacingMatches(in: safe, range: NSRange(safe.startIndex..., in: safe), withTemplate: "https://github.com")
        }
        return safe
    }

    // MARK: Names, ignore file, README, project metadata

    static func isSafePathComponent(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$"#, options: .regularExpression) != nil
    }

    /// Parses a pasted GitHub repository link such as
    /// `https://github.com/owner/repo.git` (or an SSH clone URL,
    /// `github.com/owner/repo`, or a `/tree/<branch>` link) into its owner,
    /// repository and optional branch. Returns nil for other hosts or
    /// incomplete/unsafe paths. An empty branch means the repository's
    /// default branch.
    static func parseRepositoryLink(_ raw: String) -> GitHubRepositoryReference? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("git@github.com:") {
            text = "https://github.com/" + text.dropFirst("git@github.com:".count)
        } else if text.hasPrefix("ssh://git@github.com/") {
            text = "https://github.com/" + text.dropFirst("ssh://git@github.com/".count)
        } else if !text.contains("://") {
            text = "https://" + text
        }
        guard let components = URLComponents(string: text),
              let host = components.host?.lowercased(),
              host == "github.com" || host == "www.github.com" else { return nil }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.lowercased().hasSuffix(".git") { repo = String(repo.dropLast(4)) }
        guard isSafePathComponent(owner), isSafePathComponent(repo) else { return nil }
        var branch = ""
        if parts.count >= 4, ["tree", "blob", "branches"].contains(parts[2].lowercased()) {
            branch = parts[3...].joined(separator: "/")
            if branch.lowercased().hasSuffix(".git") { branch = String(branch.dropLast(4)) }
            if branch.isEmpty || branch.contains("..") { return nil }
        } else if parts.count > 2 {
            // Unexpected path beyond owner/repo: only tree/blob links are recognizable.
            return nil
        }
        return GitHubRepositoryReference(owner: owner, repo: repo, branch: branch)
    }

    /// GitHub-friendly repository name derived from the app/project name.
    static func sanitizedRepoName(_ raw: String) -> String {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var result = ""
        var lastHyphen = false
        for scalar in lowered.unicodeScalars {
            let allowed = (scalar >= "a" && scalar <= "z") || (scalar >= "0" && scalar <= "9") || scalar == "." || scalar == "_" || scalar == "-"
            if allowed {
                result.unicodeScalars.append(scalar)
                lastHyphen = scalar == "-"
            } else if !lastHyphen {
                result.append("-")
                lastHyphen = true
            }
        }
        result = result.trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
        if result.isEmpty { result = "ios-app" }
        if result.count > 100 { result = String(result.prefix(100)).trimmingCharacters(in: CharacterSet(charactersIn: ".-_")) }
        if result.isEmpty { result = "ios-app" }
        return result
    }

    /// Existing lines are preserved; every required Xcode/build artifact entry
    /// is appended when missing.
    static func mergedGitignore(existing: String?) -> String {
        var lines: [String] = []
        var seen = Set<String>()
        for line in (existing ?? "").components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            if seen.insert(trimmed).inserted { lines.append(trimmed) }
        }
        for entry in requiredGitignoreEntries where seen.insert(entry).inserted {
            lines.append(entry)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func generateREADME(info: GitHubProjectInfo) -> String {
        let title = info.appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "iOS App" : info.appName
        let overview = info.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(title) is an iOS app built with SwiftUI and generated with iOS Build Assistant."
            : info.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let capabilities = info.capabilities.isEmpty ? "None" : info.capabilities.joined(separator: ", ")
        let packages: String
        if info.packages.isEmpty {
            packages = "None"
        } else {
            packages = info.packages.map { "- **\($0.name)** — product `\($0.productName)` from \($0.fromVersion) (\($0.url))" }.joined(separator: "\n")
        }
        return """
        # \(title)

        \(overview)

        ## App details

        | Field | Value |
        | --- | --- |
        | Bundle identifier | `\(info.bundleID)` |
        | Minimum iOS | \(info.minimum) |
        | Devices | \(info.devices.rawValue) |

        ## Capabilities

        \(capabilities)

        ## Swift Package Manager dependencies

        \(packages)

        ## Build

        Open `\(title).xcodeproj` in Xcode, or regenerate it and build from the command line:

        ```sh
        xcodegen generate
        xcodebuild -project \(title).xcodeproj -scheme \(title) -destination 'generic/platform=iOS Simulator' build
        ```

        Built with [iOS Build Assistant](https://github.com/jphermans/ios-build-assistant).
        """
        + "\n"
    }

    static func projectInfo(in folder: URL) -> GitHubProjectInfo {
        let name = folder.standardizedFileURL.lastPathComponent
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        let draft = draft(in: folder)
        let appName = firstMatch(in: yml, pattern: #"(?m)^name:\s*"?([^"\n]+?)"?\s*$"#) ?? draft?.name ?? name
        let bundleID = firstMatch(in: yml, pattern: "(?m)PRODUCT_BUNDLE_IDENTIFIER:\\s*\"?([A-Za-z0-9._-]+)\"?") ?? draft.map { "\($0.organization).\($0.name)" } ?? "com.example.\(appName)"
        let minimum = firstMatch(in: yml, pattern: #"(?is)deploymentTarget:\s*\n\s*iOS:\s*"?([0-9]+(?:\.[0-9]+){0,2})"#) ?? draft?.minimum ?? "18.0"
        let organization = draft?.organization ?? {
            if let dot = bundleID.lastIndex(of: ".") { return String(bundleID[..<dot]) }
            return "com.example"
        }()
        let devices = draft?.devices ?? .universal

        var capabilities: [String] = []
        if let draft, let saved = draft.capabilities, !saved.isEmpty {
            for raw in saved {
                if let cap = AppleCapability(rawValue: raw) {
                    if !capabilities.contains(cap.displayName) { capabilities.append(cap.displayName) }
                } else if !capabilities.contains(raw) {
                    capabilities.append(raw)
                }
            }
        } else {
            let starter = (try? String(contentsOf: folder.appendingPathComponent("App/Capabilities/AppCapabilities.swift"), encoding: .utf8))
                ?? (try? String(contentsOf: folder.appendingPathComponent("\(appName)/Capabilities/AppCapabilities.swift"), encoding: .utf8)) ?? ""
            if let match = firstMatch(in: starter, pattern: #"static let enabled:\s*\[AppCapability\]\s*=\s*\[([^\]]*)\]"#) {
                for raw in match.components(separatedBy: ",") {
                    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ".", with: "")
                    guard !value.isEmpty, let cap = AppleCapability(rawValue: value) else { continue }
                    if !capabilities.contains(cap.displayName) { capabilities.append(cap.displayName) }
                }
            }
        }
        let packages = SwiftPackageDependency.declared(in: yml)
        let prompt = draft?.prompt.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let summary: String
        if let first = prompt.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) {
            summary = first
        } else {
            summary = "\(appName) is an iOS app built with SwiftUI."
        }
        return GitHubProjectInfo(appName: appName, bundleID: bundleID, minimum: minimum, capabilities: capabilities, packages: packages, summary: summary, organization: organization, devices: devices)
    }

    static func suggestedDescription(in folder: URL) -> String {
        let info = projectInfo(in: folder)
        let text = info.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        return text == "\(info.appName) is an iOS app built with SwiftUI." ? "" : String(text.prefix(300))
    }

    static func draft(in folder: URL) -> ProjectDraft? {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        for url in entries where url.pathExtension.lowercased() == ProjectDraft.fileExtension {
            if let draft = try? ProjectDraft.decode(contentsOf: url) { return draft }
        }
        return nil
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text) else { return nil }
        let value = String(text[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Ensures `.gitignore` exists and contains all required artifact entries.
    /// Returns true when the file was created or changed.
    @discardableResult
    static func ensureGitignore(in folder: URL) throws -> Bool {
        let url = folder.appendingPathComponent(".gitignore")
        let existing = (try? String(contentsOf: url, encoding: .utf8))
        let merged = mergedGitignore(existing: existing)
        if existing == merged { return false }
        try merged.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    /// Generates `README.md` only when it is missing or empty; an existing
    /// README is never overwritten.
    @discardableResult
    static func ensureReadme(in folder: URL, info: GitHubProjectInfo? = nil) throws -> Bool {
        let url = folder.appendingPathComponent("README.md")
        if let existing = try? String(contentsOf: url, encoding: .utf8), !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return false
        }
        let content = generateREADME(info: info ?? projectInfo(in: folder))
        try content.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    // MARK: Linked repository persistence

    static func linkedRepository(forFolder folder: URL) -> GitHubRepoRef? {
        let key = folder.standardizedFileURL.path
        if let data = SettingsDatabase.data(forKey: linkedReposKey),
           let map = try? JSONDecoder().decode([String: String].self, from: data),
           let fullName = map[key], let ref = GitHubRepoRef(fullName: fullName) {
            return ref
        }
        if let draft = draft(in: folder), let fullName = draft.githubRepository, let ref = GitHubRepoRef(fullName: fullName) {
            return ref
        }
        return nil
    }

    /// Records the linked repository in the project's `.iosproject` draft (created
    /// beside the app when none exists yet) and in the settings SQLite link map.
    /// Only `owner/repo` is stored — never a token or credentialed URL.
    static func recordLinkedRepository(folder: URL, owner: String, repo: String) throws {
        let ref = GitHubRepoRef(owner: owner, repo: repo)
        let key = folder.standardizedFileURL.path
        var map: [String: String] = [:]
        if let data = SettingsDatabase.data(forKey: linkedReposKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            map = decoded
        }
        map[key] = ref.fullName
        if let data = try? JSONEncoder().encode(map) {
            SettingsDatabase.set(data, forKey: linkedReposKey)
        }
        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        if let existingURL = entries.first(where: { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }),
           var draft = try? ProjectDraft.decode(contentsOf: existingURL) {
            draft.githubRepository = ref.fullName
            try draft.encoded().write(to: existingURL, options: .atomic)
            return
        }
        let info = projectInfo(in: folder)
        var draft = ProjectDraft(
            name: info.appName,
            organization: info.organization,
            minimum: info.minimum,
            devices: info.devices,
            destinationPath: folder.deletingLastPathComponent().path,
            prompt: info.summary == "\(info.appName) is an iOS app built with SwiftUI." ? "" : info.summary,
            capabilities: info.capabilities.isEmpty ? nil : info.capabilities,
            packages: info.packages.isEmpty ? nil : info.packages,
            githubRepository: ref.fullName
        )
        draft.version = projectVersion(in: folder)
        let filename = entries.first(where: { $0.pathExtension.lowercased() == ProjectDraft.fileExtension })?.lastPathComponent ?? ProjectDraft.fileName(for: info.appName)
        try draft.encoded().write(to: folder.appendingPathComponent(filename), options: .atomic)
    }

    private static func projectVersion(in folder: URL) -> String {
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        return firstMatch(in: yml, pattern: #"(?m)MARKETING_VERSION:\s*"?([0-9]+(?:\.[0-9]+){1,2})"#) ?? "0.1.0"
    }

    // MARK: GitHub REST API

    static func makeAPIRequest(url: URL, method: String = "GET", token: String, body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("iOSBuildAssistant", forHTTPHeaderField: "User-Agent")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    func repoCreationURL(owner: String?, login: String) -> URL {
        let path: String
        if let owner = owner?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty, owner.caseInsensitiveCompare(login) != .orderedSame {
            path = "/orgs/\(owner)/repos"
        } else {
            path = "/user/repos"
        }
        return URL(string: apiBaseURL + path)!
    }

    static func repositoryCreationURL(owner: String?, login: String, baseURL: String = apiBase) -> URL {
        let base = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        let path: String
        if let owner = owner?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty, owner.caseInsensitiveCompare(login) != .orderedSame {
            guard isSafePathComponent(owner) else { return URL(string: base + "/user/repos")! }
            path = "/orgs/\(owner)/repos"
        } else {
            path = "/user/repos"
        }
        return URL(string: base + path)!
    }

    static func mapAPIError(status: Int, data: Data, response: HTTPURLResponse? = nil, operation: String = "this request") -> GitHubPublishError {
        var message = ""
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let m = object["message"] as? String { message = m }
            if let errors = object["errors"] as? [[String: Any]] {
                for error in errors {
                    let field = error["field"] as? String ?? ""
                    let code = error["code"] as? String ?? ""
                    let detail = error["message"] as? String ?? ""
                    let text = [field, code, detail].filter { !$0.isEmpty }.joined(separator: " ")
                    if !text.isEmpty { message += message.isEmpty ? text : " (\(text))" }
                }
            }
        }
        let lowered = message.lowercased()
        let scopes = response?.value(forHTTPHeaderField: "X-OAuth-Scopes")?.lowercased() ?? ""
        let hasRepoScope = scopes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.contains { $0 == "repo" || $0 == "public_repo" }
        switch status {
        case 401:
            return .invalidToken
        case 403:
            let remaining = response?.value(forHTTPHeaderField: "X-RateLimit-Remaining") ?? ""
            if lowered.contains("rate limit") || remaining == "0" {
                let detail = message.isEmpty ? "GitHub API rate limit exceeded." : "GitHub API rate limit exceeded: \(message)."
                return .api(status: 403, message: detail + " Wait a few minutes and try again, or add a classic/fine-grained token with higher limits.")
            }
            if !scopes.isEmpty && !hasRepoScope {
                return .missingScope(operation)
            }
            return .missingScope(operation)
        case 404 where operation.lowercased().contains("accessing repository "):
            let repo = operation.trimmingCharacters(in: .whitespaces)
            let prefix = "accessing repository "
            return .repositoryUnavailable(String(repo.dropFirst(prefix.count)))
        case 404 where operation.lowercased().contains("creat") || operation.lowercased().contains("push") || operation.lowercased().contains("accessing"):
            return .missingScope(operation)
        case 422:
            if lowered.contains("name already exists") || lowered.contains("already_exists") || lowered.contains("already exists") || lowered.contains("already been taken") {
                return .repositoryExists("existing repository")
            }
            return .validation(message.isEmpty ? "GitHub rejected the repository settings (HTTP 422)." : message)
        default:
            return .api(status: status, message: message.isEmpty ? "Unknown GitHub error" : message)
        }
    }

    private func decodeErrorMessage(data: Data, status: Int, response: HTTPURLResponse?, operation: String) -> GitHubPublishError {
        Self.mapAPIError(status: status, data: data, response: response, operation: operation)
    }

    func fetchIdentity(token: String) async throws -> GitHubIdentity {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GitHubPublishError.missingToken }
        guard let userURL = URL(string: apiBaseURL + "/user") else { throw GitHubPublishError.local("Invalid GitHub API URL.") }
        let (userData, userResponse) = try await perform(Self.makeAPIRequest(url: userURL, token: trimmed))
        guard let http = userResponse as? HTTPURLResponse else { throw GitHubPublishError.api(status: 0, message: "No HTTP response from GitHub.") }
        if http.statusCode != 200 {
            throw decodeErrorMessage(data: userData, status: http.statusCode, response: http, operation: "reading your GitHub account")
        }
        guard let user = try? JSONSerialization.jsonObject(with: userData) as? [String: Any],
              let login = user["login"] as? String, !login.isEmpty else {
            throw GitHubPublishError.api(status: http.statusCode, message: "GitHub did not return a login.")
        }
        let name = user["name"] as? String
        var orgs: [String] = []
        if let orgsURL = URL(string: apiBaseURL + "/user/orgs?per_page=100") {
            let (orgData, orgResponse) = try await perform(Self.makeAPIRequest(url: orgsURL, token: trimmed))
            if let orgHTTP = orgResponse as? HTTPURLResponse, orgHTTP.statusCode == 200,
               let array = try? JSONSerialization.jsonObject(with: orgData) as? [[String: Any]] {
                orgs = array.compactMap { $0["login"] as? String }.filter { !$0.isEmpty }.sorted { $0.lowercased() < $1.lowercased() }
            }
        }
        return GitHubIdentity(login: login, name: name, organizations: orgs)
    }

    private func perform(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch {
            throw GitHubPublishError.local("Could not reach GitHub: \(error.localizedDescription)")
        }
    }

    func createRepository(request: GitHubRepoRequest, token: String, login: String) async throws -> GitHubRepo {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw GitHubPublishError.missingToken }
        var body = request
        body.name = Self.sanitizedRepoName(request.name)
        let payload = body.payload()
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload) else {
            throw GitHubPublishError.validation("Could not encode the repository request.")
        }
        let url = repoCreationURL(owner: request.owner, login: login)
        let (responseData, response) = try await perform(Self.makeAPIRequest(url: url, method: "POST", token: trimmedToken, body: data))
        guard let http = response as? HTTPURLResponse else { throw GitHubPublishError.api(status: 0, message: "No HTTP response from GitHub.") }
        if http.statusCode == 201 || http.statusCode == 200 {
            return try decodeRepo(data: responseData, created: true)
        }
        throw decodeErrorMessage(data: responseData, status: http.statusCode, response: http, operation: "creating a repository")
    }

    func existingRepository(owner: String, repo: String, token: String) async throws -> GitHubRepo {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: apiBaseURL + "/repos/\(owner)/\(repo)") else {
            throw GitHubPublishError.validation("Invalid repository name.")
        }
        let (data, response) = try await perform(Self.makeAPIRequest(url: url, token: trimmedToken))
        guard let http = response as? HTTPURLResponse else { throw GitHubPublishError.api(status: 0, message: "No HTTP response from GitHub.") }
        if http.statusCode == 200 { return try decodeRepo(data: data, created: false) }
        throw decodeErrorMessage(data: data, status: http.statusCode, response: http, operation: "accessing repository \(owner)/\(repo)")
    }

    private func decodeRepo(data: Data, created: Bool) throws -> GitHubRepo {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = object["name"] as? String,
              let html = object["html_url"] as? String,
              let clone = object["clone_url"] as? String else {
            throw GitHubPublishError.api(status: 200, message: "GitHub returned an unreadable repository response.")
        }
        let ownerObject = object["owner"] as? [String: Any]
        let owner = (ownerObject?["login"] as? String) ?? ""
        let isPrivate = object["private"] as? Bool ?? false
        return GitHubRepo(owner: owner.isEmpty ? "" : owner, name: name, htmlURL: html, cloneURL: clone, isPrivate: isPrivate, created: created)
    }

    // MARK: Local Git

    static func cleanRemoteURL(owner: String, repo: String) -> String {
        "https://github.com/\(owner)/\(repo).git"
    }

    static func isCleanRemoteURL(_ value: String, owner: String, repo: String) -> Bool {
        guard let components = URLComponents(string: value) else { return false }
        return components.scheme == "https"
            && components.host?.lowercased() == "github.com"
            && components.user == nil
            && components.password == nil
            && components.path == "/\(owner)/\(repo).git"
            && !value.contains("@")
    }

    static func suggestedCommitMessage(in folder: URL) -> String {
        hasGitDirectory(in: folder) && hasHead(in: folder) ? "Update from iOS Build Assistant" : "Initial commit from iOS Build Assistant"
    }

    static func hasGitDirectory(in folder: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path, isDirectory: &isDir) && isDir.boolValue
    }

    static func hasHead(in folder: URL) -> Bool {
        guard hasGitDirectory(in: folder) else { return false }
        return (try? runGitSync(["rev-parse", "--verify", "HEAD"], in: folder))?.status == 0
    }

    struct GitPrepResult {
        let branch: String
        let committed: Bool
        let commitMessage: String?
        let previousHead: Bool
        let remoteURL: String
    }

    /// Initializes git (if needed), ensures a clean origin URL without any
    /// credentials, stages files and commits. Safe to call repeatedly.
    static func prepareLocalRepository(folder: URL, owner: String, repo: String, commitMessage: String, onProgress: ((String) -> Void)? = nil) throws -> GitPrepResult {
        guard isSafePathComponent(owner), isSafePathComponent(repo) else {
            throw GitHubPublishError.validation("Invalid GitHub owner or repository name.")
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: folder.path) else {
            throw GitHubPublishError.local("The project folder does not exist: \(folder.path)")
        }
        if !hasGitDirectory(in: folder) {
            onProgress?("Initializing Git repository (branch main)…")
            let initResult = try runGitSync(["init", "-b", "main"], in: folder)
            guard initResult.status == 0 else {
                throw GitHubPublishError.git(initResult.output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        // Local identity fallback only when git has no usable name/email.
        let existingName = (try? runGitSync(["config", "--get", "user.name"], in: folder))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if existingName.isEmpty {
            _ = try runGitSync(["config", "user.name", "iOS Build Assistant"], in: folder)
        }
        let existingEmail = (try? runGitSync(["config", "--get", "user.email"], in: folder))?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if existingEmail.isEmpty {
            _ = try runGitSync(["config", "user.email", "ios-build-assistant@users.noreply.github.com"], in: folder)
        }
        let remoteURL = cleanRemoteURL(owner: owner, repo: repo)
        let remotes = (try? runGitSync(["remote"], in: folder))?.output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) } ?? []
        if remotes.contains("origin") {
            let set = try runGitSync(["remote", "set-url", "origin", remoteURL], in: folder)
            guard set.status == 0 else { throw GitHubPublishError.git(set.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        } else {
            let add = try runGitSync(["remote", "add", "origin", remoteURL], in: folder)
            guard add.status == 0 else { throw GitHubPublishError.git(add.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        let verify = try runGitSync(["remote", "get-url", "origin"], in: folder)
        let storedURL = verify.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard verify.status == 0, isCleanRemoteURL(storedURL, owner: owner, repo: repo) else {
            throw GitHubPublishError.local("Refusing to push: the origin remote URL contains credentials or an unexpected value.")
        }
        onProgress?("Staging project files…")
        let add = try runGitSync(["add", "-A"], in: folder)
        guard add.status == 0 else { throw GitHubPublishError.git(add.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let previousHead = hasHead(in: folder)
        let diff = try runGitSync(["diff", "--cached", "--quiet"], in: folder)
        var committed = false
        var finalMessage: String?
        if diff.status == 1 {
            let message = commitMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (previousHead ? "Update from iOS Build Assistant" : "Initial commit from iOS Build Assistant")
                : commitMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            onProgress?("Creating commit: \(message)")
            let commit = try runGitSync(["commit", "-m", message], in: folder)
            guard commit.status == 0 else { throw GitHubPublishError.git(commit.output.trimmingCharacters(in: .whitespacesAndNewlines)) }
            committed = true
            finalMessage = message
        } else if diff.status != 0 {
            throw GitHubPublishError.git(diff.output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let branchResult = try runGitSync(["rev-parse", "--abbrev-ref", "HEAD"], in: folder)
        var branch = branchResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
        if branch.isEmpty || branch == "HEAD" {
            let symbolic = try runGitSync(["symbolic-ref", "--short", "HEAD"], in: folder)
            branch = symbolic.output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if branch.isEmpty { branch = "main" }
        return GitPrepResult(branch: branch, committed: committed, commitMessage: finalMessage, previousHead: previousHead, remoteURL: storedURL)
    }

    private static func askpassScript() -> String {
        """
        #!/bin/sh
        case "$1" in
          *assword*|*PASSWORD*) printf '%s\\n' "$IOSBA_GIT_TOKEN" ;;
          *) printf '%s\\n' "x-access-token" ;;
        esac
        """
    }

    static func runGitSync(_ arguments: [String], in folder: URL, environment extra: [String: String]? = nil) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.currentDirectoryURL = folder
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        if let extra { for (key, value) in extra { env[key] = value } }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }

    private static func withAskpassEnvironment<T>(token: String, _ body: ([String: String]) throws -> T) rethrows -> T {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("iosba-git-askpass-\(UUID().uuidString)", isDirectory: true)
        var created = false
        defer {
            if created { try? fm.removeItem(at: dir) }
        }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        created = true
        let script = dir.appendingPathComponent("askpass.sh")
        try? askpassScript().write(to: script, atomically: true, encoding: .utf8)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let env = [
            "GIT_ASKPASS": script.path,
            "GIT_TERMINAL_PROMPT": "0",
            "IOSBA_GIT_TOKEN": token,
        ]
        return try body(env)
    }

    // MARK: Publish

    static func defaultCommitMessage(for folder: URL) -> String {
        suggestedCommitMessage(in: folder)
    }

    // MARK: Pull / Clone

    static func openableProjectURL(in folder: URL) -> URL? {
        guard let entries = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        if let proj = entries.first(where: { $0.pathExtension.lowercased() == "xcworkspace" }) { return proj }
        if let proj = entries.first(where: { $0.pathExtension.lowercased() == "xcodeproj" }) { return proj }
        if let proj = entries.first(where: { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }) { return proj }
        return nil
    }

    static func cloneOrUpdateRepositorySync(
        folder: URL,
        owner: String,
        repo: String,
        branch: String,
        token: String?,
        onProgress: ((String) -> Void)? = nil
    ) throws -> GitHubPullResult {
        let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            return try withAskpassEnvironment(token: trimmed) { env in
                try cloneOrUpdateRepositorySyncWithEnvironment(folder: folder, owner: owner, repo: repo, branch: branch, hasToken: true, env: env, tokenForRedact: trimmed, onProgress: onProgress)
            }
        }
        return try cloneOrUpdateRepositorySyncWithEnvironment(folder: folder, owner: owner, repo: repo, branch: branch, hasToken: false, env: nil, tokenForRedact: nil, onProgress: onProgress)
    }

    private static func cloneOrUpdateRepositorySyncWithEnvironment(
        folder: URL,
        owner: String,
        repo: String,
        branch: String,
        hasToken: Bool,
        env: [String: String]?,
        tokenForRedact: String?,
        onProgress: ((String) -> Void)? = nil
    ) throws -> GitHubPullResult {
        guard isSafePathComponent(owner), isSafePathComponent(repo) else {
            throw GitHubPublishError.validation("Enter a valid GitHub owner and repository name.")
        }
        let fm = FileManager.default
        let trimmedBranch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let remoteURL = cleanRemoteURL(owner: owner, repo: repo)

        func run(_ args: [String], in directory: URL) throws -> (Int32, String) {
            let result = try runGitSync(args, in: directory, environment: env)
            return (result.status, redact(result.output, token: tokenForRedact))
        }
        func mapGitFailure(_ output: String, operation: String) -> GitHubPublishError {
            let lower = output.lowercased()
            if lower.contains("repository not found") || lower.contains("does not appear to be a git repository") || lower.contains("not found") {
                if !hasToken {
                    return .local("Repository \(owner)/\(repo) was not found or is private. Check owner/repository and, for private repositories, enter a GitHub Personal Access Token with repo scope.")
                }
                return .repositoryUnavailable("\(owner)/\(repo)")
            }
            if lower.contains("authentication failed") || lower.contains("could not read username") || lower.contains("invalid username or password") || lower.contains("permission denied") || lower.contains("403") || lower.contains("could not read from remote") {
                return hasToken ? .invalidToken : .missingToken
            }
            return .git(output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(operation) failed" : output.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        if hasGitDirectory(in: folder) {
            onProgress?("Updating existing Git checkout at \(folder.path)…")
            let remotes = (try? runGitSync(["remote"], in: folder))?.output.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) } ?? []
            if remotes.contains("origin") {
                let set = try run(["remote", "set-url", "origin", remoteURL], in: folder)
                guard set.0 == 0 else { throw mapGitFailure(set.1, operation: "configuring origin") }
            } else {
                let add = try run(["remote", "add", "origin", remoteURL], in: folder)
                guard add.0 == 0 else { throw mapGitFailure(add.1, operation: "configuring origin") }
            }
            let verify = try runGitSync(["remote", "get-url", "origin"], in: folder)
            guard verify.status == 0, isCleanRemoteURL(verify.output.trimmingCharacters(in: .whitespacesAndNewlines), owner: owner, repo: repo) else {
                throw GitHubPublishError.local("Refusing to pull: the origin remote URL contains credentials or an unexpected value.")
            }
            var targetBranch = trimmedBranch
            if targetBranch.isEmpty {
                let current = try runGitSync(["rev-parse", "--abbrev-ref", "HEAD"], in: folder)
                targetBranch = current.output.trimmingCharacters(in: .whitespacesAndNewlines)
                if targetBranch.isEmpty || targetBranch == "HEAD" { targetBranch = "main" }
            }
            onProgress?("Fetching origin/\(targetBranch)…")
            let fetch = try run(["fetch", "origin"], in: folder)
            guard fetch.0 == 0 else { throw mapGitFailure(fetch.1, operation: "fetching") }
            onProgress?("Pulling \(targetBranch) (fast-forward only)…")
            let pull = try run(["pull", "--ff-only", "origin", targetBranch], in: folder)
            guard pull.0 == 0 else { throw mapGitFailure(pull.1, operation: "pulling") }
            onProgress?("Updated \(owner)/\(repo) on branch \(targetBranch).")
            return GitHubPullResult(folder: folder, cloned: false, branch: targetBranch, output: pull.1)
        }

        // Clone a new folder. Refuse to clone over unrelated existing files.
        let existing = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.filter { $0.lastPathComponent != ".DS_Store" } ?? []
        if !existing.isEmpty {
            throw GitHubPublishError.local("Destination folder already exists and is not a Git repository: \(folder.path). Choose another destination folder.")
        }
        let parent = folder.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let cloneURL = trimmedBranch.isEmpty ? remoteURL : remoteURL
        onProgress?("Cloning \(owner)/\(repo)\(trimmedBranch.isEmpty ? "" : " (branch \(trimmedBranch))") into \(folder.path)…")
        var args = ["clone", "--origin", "origin"]
        if !trimmedBranch.isEmpty { args += ["--branch", trimmedBranch, "--single-branch"] }
        args += [cloneURL, folder.path]
        let result = try runGitSync(args, in: parent, environment: env)
        let output = redact(result.output, token: tokenForRedact)
        guard result.status == 0 else { throw mapGitFailure(output, operation: "cloning") }
        let branchResult = try runGitSync(["rev-parse", "--abbrev-ref", "HEAD"], in: folder)
        let clonedBranch = branchResult.output.trimmingCharacters(in: .whitespacesAndNewlines)
        onProgress?("Cloned \(owner)/\(repo) into \(folder.path) on branch \(clonedBranch.isEmpty ? "main" : clonedBranch).")
        return GitHubPullResult(folder: folder, cloned: true, branch: clonedBranch.isEmpty ? "main" : clonedBranch, output: output)
    }

    /// Clones a public repository (no token needed) or private/accessible
    /// repository (with the mcp.github PAT) and pulls fast-forward updates into
    /// an existing checkout. Remote stays the clean https GitHub URL.
    func pullRepository(
        folder: URL,
        owner: String,
        repo: String,
        branch: String = "",
        token: String?,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> GitHubPullResult {
        let trimmedToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let progress: @Sendable (String) -> Void = { line in onProgress(Self.redact(line, token: trimmedToken.isEmpty ? nil : trimmedToken)) }
        try Task.checkCancellation()
        progress(trimmedToken.isEmpty ? "Pulling \(owner)/\(repo) (public, no token)…" : "Verifying access to \(owner)/\(repo)…")
        if !trimmedToken.isEmpty {
            let identity = try await fetchIdentity(token: trimmedToken)
            progress("Signed in as \(identity.login).")
            _ = try await existingRepository(owner: owner, repo: repo, token: trimmedToken)
            progress("Repository \(owner)/\(repo) is accessible.")
        }
        try Task.checkCancellation()
        return try await Task.detached(priority: .userInitiated) {
            try Self.cloneOrUpdateRepositorySync(folder: folder, owner: owner, repo: repo, branch: branch, token: trimmedToken.isEmpty ? nil : trimmedToken) { line in
                progress(line)
            }
        }.value
    }

    func publish(
        folder: URL,
        owner: String?,
        repositoryName: String,
        description: String,
        isPrivate: Bool,
        commitMessage: String,
        token: String,
        allowExistingRepo: Bool = true,
        onProgress: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> GitHubPublishResult {
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw GitHubPublishError.missingToken }
        let progress: @Sendable (String) -> Void = { line in onProgress(Self.redact(line, token: trimmedToken)) }
        try Task.checkCancellation()
        progress("Checking GitHub token and account…")
        let identity = try await fetchIdentity(token: trimmedToken)
        try Task.checkCancellation()
        progress("Signed in as \(identity.login).")
        let sanitized = Self.sanitizedRepoName(repositoryName)
        guard !sanitized.isEmpty, Self.isSafePathComponent(sanitized) else {
            throw GitHubPublishError.validation("Enter a valid repository name (letters, numbers, dots, underscores or hyphens).")
        }
        let chosenOwner = (owner?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? owner! : identity.login)
        guard Self.isSafePathComponent(chosenOwner) else {
            throw GitHubPublishError.validation("Choose a valid GitHub owner or organization.")
        }
        try Task.checkCancellation()
        progress("Creating repository \(chosenOwner)/\(sanitized) (\(isPrivate ? "private" : "public"))…")
        let request = GitHubRepoRequest(name: sanitized, description: description.trimmingCharacters(in: .whitespacesAndNewlines), isPrivate: isPrivate, owner: chosenOwner)
        var repository: GitHubRepo
        do {
            repository = try await createRepository(request: request, token: trimmedToken, login: identity.login)
        } catch GitHubPublishError.repositoryExists(let existingName) {
            guard allowExistingRepo else {
                throw GitHubPublishError.repositoryExists(existingName)
            }
            progress("Repository \(chosenOwner)/\(sanitized) already exists — using the existing repository.")
            repository = try await existingRepository(owner: chosenOwner, repo: sanitized, token: trimmedToken)
        }
        let repoOwner = repository.owner.isEmpty ? chosenOwner : repository.owner
        let repoName = repository.name
        progress("Repository ready: \(repository.htmlURL)")

        progress("Preparing project folder \(folder.lastPathComponent)…")
        let gitignoreChanged = try Self.ensureGitignore(in: folder)
        progress(gitignoreChanged ? "Wrote/updated .gitignore (Xcode/build artifacts excluded)." : ".gitignore already excludes Xcode/build artifacts.")
        let readmeWritten = try Self.ensureReadme(in: folder)
        progress(readmeWritten ? "Generated README.md." : "Kept existing README.md.")
        try Self.recordLinkedRepository(folder: folder, owner: repoOwner, repo: repoName)

        try Task.checkCancellation()
        progress("Preparing local Git repository and remote…")
        let prep = try await Task.detached(priority: .userInitiated) {
            try Self.prepareLocalRepository(folder: folder, owner: repoOwner, repo: repoName, commitMessage: commitMessage) { line in
                progress(line)
            }
        }.value
        progress(prep.committed ? "Committed on branch \(prep.branch)." : "No new changes to commit on branch \(prep.branch).")
        try Task.checkCancellation()
        progress("Pushing branch \(prep.branch) to \(Self.cleanRemoteURL(owner: repoOwner, repo: repoName))…")

        let pushOutput: String
        let pushStatus: Int32
        do {
            let result = try await Task.detached(priority: .userInitiated) { () throws -> (Int32, String) in
                try Self.withAskpassEnvironment(token: trimmedToken) { env in
                    try Self.runGitSync(["push", "-u", "origin", prep.branch], in: folder, environment: env)
                }
            }.value
            pushStatus = result.0
            pushOutput = Self.redact(result.1, token: trimmedToken)
        } catch {
            let message = Self.redact(error.localizedDescription, token: trimmedToken)
            throw GitHubPublishError.git(message)
        }
        guard pushStatus == 0 else {
            let lowered = pushOutput.lowercased()
            if lowered.contains("authentication failed") || lowered.contains("could not read username") || lowered.contains("invalid username or password") {
                throw GitHubPublishError.invalidToken
            }
            if lowered.contains("403") || lowered.contains("permission denied") || lowered.contains("repository not found") || lowered.contains("not found") {
                throw GitHubPublishError.missingScope("pushing to \(repoOwner)/\(repoName)")
            }
            let detail = pushOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitHubPublishError.git(detail.isEmpty ? "git push exited with status \(pushStatus)" : detail)
        }
        progress("Published \(repository.htmlURL)")
        return GitHubPublishResult(repository: repository, branch: prep.branch, committed: prep.committed, commitMessage: prep.commitMessage)
    }
}
