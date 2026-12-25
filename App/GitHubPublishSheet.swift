import SwiftUI
import AppKit

struct GitHubPublishTarget: Identifiable {
    let id = UUID()
    let folder: URL
    let appName: String
    let initialDescription: String?
    let linkedRepo: GitHubRepoRef?
}

@MainActor
struct GitHubPublishSheet: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.dismiss) private var dismiss
    let target: GitHubPublishTarget
    var onPublished: (GitHubRepo) -> Void = { _ in }

    @State private var hasStoredToken: Bool
    @State private var maskedToken: String?
    @State private var tokenInput = ""
    @State private var editingToken = false
    @State private var identity: GitHubIdentity?
    @State private var connecting = false
    @State private var selectedOwner: String
    @State private var repoName: String
    @State private var descriptionText: String
    @State private var isPrivate = true
    @State private var commitMessage: String
    @State private var busy = false
    @State private var progress: [String] = []
    @State private var errorMessage: String?
    @State private var publishedURL: String?
    @State private var publishTask: Task<Void, Never>?

    init(target: GitHubPublishTarget, onPublished: @escaping (GitHubRepo) -> Void = { _ in }) {
        self.target = target
        self.onPublished = onPublished
        let initialRepo = target.linkedRepo?.repo ?? target.appName
        let initialDescription = target.initialDescription ?? GitHubPublisher.suggestedDescription(in: target.folder)
        _hasStoredToken = State(initialValue: GitHubPublisher.storedToken() != nil)
        _maskedToken = State(initialValue: GitHubPublisher.maskedStoredToken())
        _selectedOwner = State(initialValue: target.linkedRepo?.owner ?? "")
        _repoName = State(initialValue: GitHubPublisher.sanitizedRepoName(initialRepo))
        _descriptionText = State(initialValue: initialDescription)
        _commitMessage = State(initialValue: GitHubPublisher.defaultCommitMessage(for: target.folder))
    }

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var accounts: [GitHubAccount] {
        var list = identity?.accounts ?? []
        if let linked = target.linkedRepo, let identity, !list.contains(where: { $0.login.caseInsensitiveCompare(linked.owner) == .orderedSame }) {
            list.append(GitHubAccount(login: linked.owner, isOrganization: linked.owner.caseInsensitiveCompare(identity.login) != .orderedSame))
        }
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.up.to.line.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(appAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Push to GitHub").appFont(.title3, weight: .bold)
                    Text(target.folder.lastPathComponent + " · publish to a new or existing GitHub repository")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button("Close") { closeSheet() }
                    .controlSize(.small)
                    .disabled(busy)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    connectionCard
                    repoCard
                    if !progress.isEmpty { progressCard }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if let publishedURL {
                        successCard(url: publishedURL)
                    }
                }
                .padding(18)
            }
            Divider()
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small) }
                Text(statusLine)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button(busy ? "Cancel Push" : "Cancel") { cancelOrClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Push to GitHub") { startPublish() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .disabled(!canPublish)
                    .help("Create the repository if needed, prepare .gitignore/README, commit and push using a transient token helper (never stored in .git/config or logs).")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 760, height: 720)
        .background(canvas)
        .task { await initialConnect() }
        .onDisappear { publishTask?.cancel() }
    }

    // MARK: Cards

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("GitHub account", systemImage: "person.crop.circle")
                .appFont(.headline)
            if let identity {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Connected as \(identity.login)" + (identity.name.map { " (\($0))" } ?? ""))
                            .appFont(.callout, weight: .semibold)
                        Text("Personal Access Token stored in settings.sqlite3\(maskedToken.map { " · \($0)" } ?? "") — reused from MCP GitHub (mcp.github).")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if !editingToken {
                        Button("Change Token…") { editingToken = true; errorMessage = nil }
                            .controlSize(.small)
                    }
                }
                if identity.organizations.isEmpty {
                    Text("No organizations returned for this token; pushing as \(identity.login).")
                        .appFont(.caption2).foregroundStyle(.secondary)
                }
            } else if hasStoredToken && !editingToken && connecting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting with the saved GitHub token\(maskedToken.map { " (\($0))" } ?? "")…")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Change Token…") { editingToken = true; errorMessage = nil }
                        .controlSize(.small)
                }
            } else {
                Text("Use a classic GitHub Personal Access Token with repo scope (public_repo is enough for public repositories only), or a fine-grained token with access to the target repository and Contents: Read and write (plus Administration: Read and write to create repositories or push new ones). The token is stored only in the SQLite tokens table under mcp.github, never in .git/config, remotes, project files or logs.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !hasStoredToken || editingToken || (identity == nil && !connecting) {
                HStack(spacing: 8) {
                    SecureField("GitHub Personal Access Token", text: $tokenInput)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("GitHub Personal Access Token")
                    Button(editingToken && hasStoredToken ? "Save New Token" : "Save & Connect") {
                        saveAndConnect()
                    }
                    .controlSize(.small)
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || connecting || busy)
                }
            }
            HStack(spacing: 8) {
                Button("Open github.com") { openURL("https://github.com") }
                    .controlSize(.small)
                    .help("Open GitHub in your browser")
                Button("Create a PAT…") { openURL("https://github.com/settings/tokens") }
                    .controlSize(.small)
                    .help("Open GitHub Personal Access Token settings; use a classic token with repo scope (or public_repo for public repositories), or a fine-grained token with repository Contents: Read and write access")
                if connecting { ProgressView().controlSize(.small) }
                Spacer()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var repoCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Repository", systemImage: "folder.badge.plus")
                .appFont(.headline)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Owner").appFont(.caption2).foregroundStyle(.secondary)
                    if accounts.isEmpty {
                        Text(identity?.login ?? "Connect GitHub first")
                            .appFont(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    } else {
                        Picker("Owner", selection: $selectedOwner) {
                            ForEach(accounts) { account in
                                Text(account.label).tag(account.login)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                    }
                }
                .frame(width: 260)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Repository name").appFont(.caption2).foregroundStyle(.secondary)
                    TextField("Repository name", text: $repoName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Repository name")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Description (optional)").appFont(.caption2).foregroundStyle(.secondary)
                TextField("Description", text: $descriptionText, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .lineLimit(2...4)
                    .accessibilityLabel("Repository description")
            }
            HStack(spacing: 14) {
                Picker("Visibility", selection: $isPrivate) {
                    Text("Private").tag(true)
                    Text("Public").tag(false)
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .frame(width: 210)
                .accessibilityLabel("Repository visibility")
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Commit message").appFont(.caption2).foregroundStyle(.secondary)
                TextField("Commit message", text: $commitMessage)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .accessibilityLabel("Commit message")
                Text("Initial commit from iOS Build Assistant for a new repository; Update from iOS Build Assistant for later pushes. The linked owner/repo is saved in the project's .iosproject draft so next pushes default to it.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let linked = target.linkedRepo {
                Label("Linked repository: \(linked.fullName) — Push updates this repository.", systemImage: "link")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Progress", systemImage: "terminal")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(progress.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.primary.opacity(0.9))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .id(index)
                        }
                    }
                }
                .frame(maxHeight: 140)
                .onChange(of: progress.count) { _, newValue in
                    if newValue > 0 { proxy.scrollTo(newValue - 1, anchor: .bottom) }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func successCard(url: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Pushed to GitHub", systemImage: "checkmark.seal.fill")
                .appFont(.callout, weight: .semibold)
                .foregroundStyle(.green)
            Text(url)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { openURL(url) } label: {
                    Label("Open on GitHub", systemImage: "safari")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.small)
                Button("Done") { closeSheet() }
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
    }

    private var canPublish: Bool {
        identity != nil && !busy && !connecting && !selectedOwner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !repoName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && GitHubPublisher.storedToken() != nil
    }

    private var statusLine: String {
        if busy { return "Publishing \(target.folder.lastPathComponent)…" }
        if connecting { return "Checking GitHub token…" }
        if publishedURL != nil { return "Repository published." }
        if identity != nil { return "Ready to push to GitHub." }
        return hasStoredToken ? "Connecting GitHub…" : "Enter a GitHub Personal Access Token to continue."
    }

    // MARK: Actions

    private func initialConnect() async {
        refreshStoredToken()
        guard let token = GitHubPublisher.storedToken() else { return }
        await connect(token: token, saveAfterSuccess: false)
    }

    private func refreshStoredToken() {
        hasStoredToken = GitHubPublisher.storedToken() != nil
        maskedToken = GitHubPublisher.maskedStoredToken()
    }

    private func saveAndConnect() {
        let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        Task {
            if await connect(token: token, saveAfterSuccess: true) {
                tokenInput = ""
                editingToken = false
            }
        }
    }

    @discardableResult
    private func connect(token: String, saveAfterSuccess: Bool) async -> Bool {
        connecting = true
        errorMessage = nil
        progress = ["Checking GitHub token and account…"]
        defer { connecting = false }
        let publisher = GitHubPublisher()
        do {
            let fetched = try await publisher.fetchIdentity(token: token)
            if saveAfterSuccess {
                guard GitHubPublisher.saveToken(token) else {
                    errorMessage = "Could not store the GitHub token in settings.sqlite3."
                    return false
                }
            }
            identity = fetched
            if selectedOwner.isEmpty || !fetched.accounts.contains(where: { $0.login == selectedOwner }) {
                if let linkedOwner = target.linkedRepo?.owner {
                    selectedOwner = linkedOwner
                } else if !selectedOwner.isEmpty && fetched.login != selectedOwner {
                    // Keep an existing custom/org owner entered earlier only if valid; otherwise default to personal.
                    selectedOwner = fetched.login
                } else {
                    selectedOwner = fetched.login
                }
            }
            refreshStoredToken()
            progress.append("Signed in as \(fetched.login)" + (fetched.organizations.isEmpty ? "." : " · organizations: \(fetched.organizations.joined(separator: ", "))."))
            return true
        } catch {
            let safe = GitHubPublisher.redact(error.localizedDescription, token: token)
            errorMessage = safe
            progress.append("Connection failed: \(safe)")
            if !saveAfterSuccess { editingToken = true }
            return false
        }
    }

    private func startPublish() {
        guard let token = GitHubPublisher.storedToken() else {
            errorMessage = GitHubPublishError.missingToken.localizedDescription
            return
        }
        busy = true
        errorMessage = nil
        publishedURL = nil
        progress = []
        let folder = target.folder
        let owner = selectedOwner
        let repo = repoName
        let desc = descriptionText
        let priv = isPrivate
        let message = commitMessage
        publishTask = Task {
            do {
                let publisher = GitHubPublisher()
                let result = try await publisher.publish(
                    folder: folder,
                    owner: owner,
                    repositoryName: repo,
                    description: desc,
                    isPrivate: priv,
                    commitMessage: message,
                    token: token,
                    onProgress: { line in
                        Task { @MainActor in progress.append(line) }
                    }
                )
                publishedURL = result.repository.htmlURL
                onPublished(result.repository)
                openURL(result.repository.htmlURL)
                closeSheet()
                // Keep the editable name/commit defaults aligned with the published repo.
                repoName = result.repository.name
                selectedOwner = result.repository.owner.isEmpty ? owner : result.repository.owner
                commitMessage = "Update from iOS Build Assistant"
            } catch is CancellationError {
                progress.append("Push cancelled.")
            } catch {
                let safe = GitHubPublisher.redact(error.localizedDescription, token: token)
                errorMessage = safe
                progress.append("Stopped: \(safe)")
            }
            busy = false
            publishTask = nil
        }
    }

    private func cancelOrClose() {
        if busy {
            publishTask?.cancel()
            progress.append("Cancelling…")
        } else {
            closeSheet()
        }
    }

    private func closeSheet() {
        publishTask?.cancel()
        dismiss()
    }

    private func openURL(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
