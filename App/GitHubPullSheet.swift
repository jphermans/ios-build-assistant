import SwiftUI
import AppKit

@MainActor
struct GitHubPullSheet: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.dismiss) private var dismiss
    var onOpen: (URL) -> Void = { _ in }

    @State private var hasStoredToken: Bool
    @State private var maskedToken: String?
    @State private var useToken: Bool
    @State private var tokenInput = ""
    @State private var repositoryLink = ""
    @State private var owner = ""
    @State private var repo = ""
    @State private var branch = ""
    @State private var linkNotice: String?
    @State private var parentPath = "~/Developer"
    @State private var busy = false
    @State private var progress: [String] = []
    @State private var errorMessage: String?
    @State private var pulledFolder: URL?
    @State private var pullTask: Task<Void, Never>?

    init(onOpen: @escaping (URL) -> Void = { _ in }) {
        self.onOpen = onOpen
        let stored = GitHubPublisher.storedToken() != nil
        _hasStoredToken = State(initialValue: stored)
        _maskedToken = State(initialValue: GitHubPublisher.maskedStoredToken())
        _useToken = State(initialValue: stored)
    }

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    /// Resolves the effective owner/repository/branch from the pasted link or
    /// the manual fields. The link fills the fields automatically; if you edit
    /// the fields manually afterwards, the manual owner/repo win. Empty branch
    /// means git uses the repository's standard default branch.
    private var resolvedReference: GitHubRepositoryReference? {
        let ownerValue = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let repoValue = repo.trimmingCharacters(in: .whitespacesAndNewlines)
        let branchValue = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let linkValue = repositoryLink.trimmingCharacters(in: .whitespacesAndNewlines)
        if !linkValue.isEmpty, let ref = GitHubPublisher.parseRepositoryLink(linkValue) {
            let fieldsMatchOrEmpty = (ownerValue.isEmpty || ownerValue == ref.owner) && (repoValue.isEmpty || repoValue == ref.repo)
            if fieldsMatchOrEmpty {
                return GitHubRepositoryReference(owner: ref.owner, repo: ref.repo, branch: branchValue.isEmpty ? ref.branch : branchValue)
            }
        }
        guard GitHubPublisher.isSafePathComponent(ownerValue), GitHubPublisher.isSafePathComponent(repoValue) else { return nil }
        return GitHubRepositoryReference(owner: ownerValue, repo: repoValue, branch: branchValue)
    }

    private var resolvedFolder: URL {
        let parent = URL(fileURLWithPath: (parentPath as NSString).expandingTildeInPath, isDirectory: true)
        let name = resolvedReference?.repo ?? repo.trimmingCharacters(in: .whitespacesAndNewlines)
        return parent.appendingPathComponent(name, isDirectory: true)
    }

    private var canPull: Bool {
        !busy && resolvedReference != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.to.line.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(appAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pull from GitHub").appFont(.title3, weight: .bold)
                    Text("Clone a public repository or pull updates for a public/private repository you can access")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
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
                    tokenCard
                    formCard
                    if !progress.isEmpty { progressCard }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if let pulledFolder { successCard(folder: pulledFolder) }
                }
                .padding(18)
            }
            Divider()
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small) }
                Text(statusLine).appFont(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(busy ? "Cancel Pull" : "Cancel") { cancelOrClose() }
                    .keyboardShortcut(.cancelAction)
                Button("Clone / Pull") { startPull() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .disabled(!canPull)
                    .help("Clone into the parent folder/<repo>, or pull --ff-only when that folder is already a Git checkout. Remote URLs never contain the PAT.")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .frame(width: 760, height: 690)
        .background(canvas)
        .onChange(of: repositoryLink) { _, newValue in applyRepositoryLink(from: newValue) }
        .onDisappear { pullTask?.cancel() }
    }

    private var tokenCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Authentication", systemImage: "key.fill").appFont(.headline)
            Toggle("Use saved GitHub Personal Access Token for private repositories", isOn: $useToken)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .disabled(busy)
            Text(hasStoredToken ? "Token stored in settings.sqlite3 under mcp.github\(maskedToken.map { " · \($0)" } ?? ""). Public repositories can be pulled without a token; private repositories need a classic PAT with repo scope." : "No saved token. Public repositories can be cloned without a token; for a private repository create a classic PAT with repo scope and save it below (stored only in the SQLite tokens table under mcp.github).")
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SecureField(hasStoredToken ? "Replace GitHub Personal Access Token (optional)" : "GitHub Personal Access Token (private repos)", text: $tokenInput)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .accessibilityLabel("GitHub Personal Access Token")
                Button("Save Token") { saveToken() }
                    .controlSize(.small)
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                Button("Open github.com") { openURL("https://github.com") }
                    .controlSize(.small)
                Button("Create a PAT…") { openURL("https://github.com/settings/tokens") }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Repository", systemImage: "shippingbox").appFont(.headline)
            VStack(alignment: .leading, spacing: 4) {
                Text("Repository link — paste a GitHub URL and owner, repository and branch are filled in").appFont(.caption2).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("https://github.com/owner/repo.git", text: $repositoryLink)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("GitHub repository link")
                        .onSubmit { applyRepositoryLink(from: repositoryLink, announce: true) }
                    Button("Use Link") { applyRepositoryLink(from: repositoryLink, announce: true) }
                        .controlSize(.small)
                        .disabled(busy || repositoryLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let linkNotice {
                    Text(linkNotice).appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Example: https://github.com/owner/repo.git — leave Branch empty to use the repository's standard default branch.").appFont(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Owner / organization").appFont(.caption2).foregroundStyle(.secondary)
                    TextField("owner", text: $owner)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Repository owner")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Repository").appFont(.caption2).foregroundStyle(.secondary)
                    TextField("repo", text: $repo)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Repository name")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Branch (optional — empty uses default branch)").appFont(.caption2).foregroundStyle(.secondary)
                    TextField("default branch", text: $branch)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Branch")
                }
                .frame(width: 140)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Parent folder — cloned to <parent>/<repo>; if that folder is already a Git checkout it is pulled instead").appFont(.caption2).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("~/Developer", text: $parentPath)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Parent folder")
                    Button("Choose…") { chooseParentFolder() }
                        .controlSize(.small)
                }
                if !repo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Destination: \(resolvedFolder.path)").appFont(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Progress", systemImage: "terminal").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(progress.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.system(size: 11, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                    }
                }
            }
            .frame(maxHeight: 140)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func successCard(folder: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Repository ready", systemImage: "checkmark.seal.fill").appFont(.callout, weight: .semibold).foregroundStyle(.green)
            Text(folder.path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).textSelection(.enabled)
            HStack(spacing: 8) {
                Button {
                    let url = GitHubPublisher.openableProjectURL(in: folder) ?? folder
                    dismiss()
                    onOpen(url)
                } label: {
                    Label("Open Project", systemImage: "hammer")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.small)
                Button("Done") { closeSheet() }.controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.green.opacity(0.25)))
    }

    private var statusLine: String {
        if busy { return "Cloning / pulling \(owner)/\(repo)…" }
        if pulledFolder != nil { return "Repository is ready." }
        return "Enter owner and repository, then Clone / Pull."
    }

    private func saveToken() {
        let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        guard GitHubPublisher.saveToken(token) else {
            errorMessage = "Could not store the GitHub token in settings.sqlite3."
            return
        }
        hasStoredToken = true
        maskedToken = GitHubPublisher.maskedStoredToken()
        useToken = true
        tokenInput = ""
        errorMessage = nil
        progress = ["GitHub token saved in settings.sqlite3 (mcp.github)."]
    }

    private func applyRepositoryLink(from raw: String, announce: Bool = false) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            linkNotice = nil
            return
        }
        if let ref = GitHubPublisher.parseRepositoryLink(trimmed) {
            owner = ref.owner
            repo = ref.repo
            branch = ref.branch
            linkNotice = "Using \(ref.owner)/\(ref.repo) on \(ref.branch.isEmpty ? "the default branch" : "branch \(ref.branch)")."
            if announce { errorMessage = nil }
        } else {
            linkNotice = "Not recognized yet. Use a full GitHub link like https://github.com/owner/repo.git."
            if announce { errorMessage = "Enter a full GitHub repository link such as https://github.com/owner/repo.git." }
        }
    }

    private func startPull() {
        if !tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { saveToken() }
        guard let reference = resolvedReference else {
            if !repositoryLink.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, GitHubPublisher.parseRepositoryLink(repositoryLink) == nil {
                errorMessage = "Enter a full GitHub repository link such as https://github.com/owner/repo.git, or enter a valid owner and repository name (letters, numbers, dots, underscores or hyphens)."
            } else {
                errorMessage = "Enter a valid GitHub owner and repository name (letters, numbers, dots, underscores or hyphens), or paste a repository link."
            }
            return
        }
        let ownerValue = reference.owner
        let repoValue = reference.repo
        let token: String? = useToken ? GitHubPublisher.storedToken() : nil
        if useToken && token == nil {
            errorMessage = "No saved GitHub token. Save one above for a private repository, or turn off Use saved GitHub token for a public repository."
            return
        }
        let folder = resolvedFolder
        busy = true
        errorMessage = nil
        pulledFolder = nil
        progress = []
        let branchValue = reference.branch
        pullTask = Task {
            do {
                let publisher = GitHubPublisher()
                let result = try await publisher.pullRepository(folder: folder, owner: ownerValue, repo: repoValue, branch: branchValue, token: token) { line in
                    Task { @MainActor in progress.append(line) }
                }
                pulledFolder = result.folder
                progress.append(result.cloned ? "Clone complete: \(result.folder.lastPathComponent) (branch \(result.branch))." : "Pull complete: \(result.folder.lastPathComponent) is up to date (branch \(result.branch)).")
                let openTarget = GitHubPublisher.openableProjectURL(in: result.folder) ?? result.folder
                dismiss()
                onOpen(openTarget)
            } catch is CancellationError {
                progress.append("Pull cancelled.")
            } catch {
                let safe = GitHubPublisher.redact(error.localizedDescription, token: token)
                errorMessage = safe
                progress.append("Stopped: \(safe)")
            }
            busy = false
            pullTask = nil
        }
    }

    private func chooseParentFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose Parent Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: (parentPath as NSString).expandingTildeInPath, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            parentPath = url.path
        }
    }

    private func cancelOrClose() {
        if busy {
            pullTask?.cancel()
            progress.append("Cancelling…")
        } else {
            closeSheet()
        }
    }

    private func closeSheet() {
        pullTask?.cancel()
        dismiss()
    }

    private func openURL(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
