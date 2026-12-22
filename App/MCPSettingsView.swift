import SwiftUI

/// MCP Servers settings tab: built-in Context7 (optional API key), DeepWiki
/// (keyless) and GitHub (Personal Access Token required) presets, plus
/// user-added remote Streamable HTTP servers.
@MainActor struct MCPSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @State private var servers: [MCPServerConfig] = MCPStore.load()
    @State private var tokens: [String: String] = [:]
    @State private var showTokens: Set<String> = []
    @State private var testResults: [String: (text: String, isError: Bool)] = [:]
    @State private var testing: Set<String> = []
    @State private var useMCP = MCPStore.useDuringGeneration
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var showingAdd = false
    @State private var newName = ""
    @State private var newURL = ""
    @State private var newToken = ""
    @State private var showNewToken = false
    @State private var showMCPHelp = false

    private var canvas: Color { .clear }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                mcpGuide
                serversPanel
                addPanel
                usagePanel
            }
            .padding(18)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task { loadTokens() }
        .onChange(of: useMCP) { _, value in
            MCPStore.setUseDuringGeneration(value)
            statusMessage = value ? "MCP servers will be used during Create with AI." : "MCP servers are turned off for Create with AI."
            statusIsError = false
        }
    }

    private var mcpEnabledCount: Int { servers.filter(\.enabled).count }

    private var mcpGuide: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "puzzlepiece.extension.fill")
                    .foregroundStyle(appAccent)
                    .font(.system(size: 16 * appFontScale, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Optional up-to-date context for the AI")
                        .appFont(.callout, weight: .semibold)
                    Text("MCP lets the coding agent look up fresh framework docs and code for one prompt. Leave it off if you want a simple setup — nothing here is required to build apps.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                mcpPill(icon: "checkmark.circle", text: "\(mcpEnabledCount) of \(servers.count) servers enabled")
                mcpPill(icon: "sparkles", text: useMCP ? "Used in prompts: On" : "Used in prompts: Off")
                Spacer(minLength: 0)
            }
            DisclosureGroup(isExpanded: $showMCPHelp) {
                Text("MCP (Model Context Protocol) servers give the coding agent up-to-date documentation. Enabled servers are queried automatically during Create with AI when useful — Context7 resolves the framework (SwiftUI, SwiftData, Charts, MapKit…), DeepWiki answers questions about a GitHub repository mentioned as owner/repo, and GitHub (with a Personal Access Token) searches code/repositories or reads file contents from GitHub. Each server can be enabled or disabled independently. Tokens are stored in the protected owner-only SQLite tokens table, never in UserDefaults, project files, drafts or logs.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            } label: {
                Label("How MCP servers work", systemImage: "questionmark.circle")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private func mcpPill(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .appFont(.caption2, weight: .semibold)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.primary.opacity(0.05), in: Capsule())
    }

    private var serversPanel: some View {
        panel("MCP servers", icon: "puzzlepiece.extension.fill") {
            VStack(alignment: .leading, spacing: 11) {
                Toggle("Use enabled MCP servers during Create with AI", isOn: $useMCP)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                ForEach(servers) { server in
                    serverRow(server)
                    if server.id != servers.last?.id { Divider().opacity(0.6) }
                }
                if let statusMessage {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func serverRow(_ server: MCPServerConfig) -> some View {
        let enabledBinding = Binding<Bool>(
            get: { servers.first(where: { $0.id == server.id })?.enabled ?? server.enabled },
            set: { newValue in
                guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
                servers[index].enabled = newValue
                MCPStore.save(servers)
                statusMessage = newValue ? "\(server.name) enabled for Create with AI." : "\(server.name) disabled."
                statusIsError = false
            }
        )
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Toggle("Enable \(server.name)", isOn: enabledBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(server.name).appFont(.callout, weight: .semibold)
                        if server.builtIn {
                            Text("Built-in")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(appAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appAccent.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(server.url)
                        .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 4)
                Button(testing.contains(server.id) ? "Testing…" : "Test") { testServer(server) }
                    .controlSize(.small)
                    .disabled(testing.contains(server.id))
                    .help("Connect with MCP initialize + tools/list and report the server's tools")
                if !server.builtIn {
                    Button(role: .destructive) { removeServer(server) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Remove \(server.name) and its stored token")
                    .accessibilityLabel("Remove \(server.name)")
                }
            }
            if !server.isDeepWiki {
                HStack(spacing: 6) {
                    if showTokens.contains(server.id) {
                        TextField(tokenPlaceholder(server), text: tokenBinding(for: server))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .accessibilityLabel("\(server.name) API token")
                    } else {
                        SecureField(tokenPlaceholder(server), text: tokenBinding(for: server))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .accessibilityLabel("\(server.name) API token")
                    }
                    Button { toggleTokenVisibility(server.id) } label: {
                        Image(systemName: showTokens.contains(server.id) ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help(showTokens.contains(server.id) ? "Hide token" : "Show token")
                    .accessibilityLabel(showTokens.contains(server.id) ? "Hide token" : "Show token")
                    Button("Save") { saveServer(server) }
                        .controlSize(.small)
                        .help("Store \(server.name)'s token in the protected SQLite tokens table and save server settings")
                    Button("Clear") { clearServerToken(server) }
                        .controlSize(.small)
                        .disabled((tokens[server.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && MCPStore.token(for: server) == nil)
                        .help("Remove the stored token for \(server.name) from the protected SQLite tokens table")
                }
            }
            if server.isGitHub {
                VStack(alignment: .leading, spacing: 4) {
                    Text("GitHub MCP is GitHub's remote Streamable HTTP MCP server at https://api.githubcopilot.com/mcp/. A GitHub Personal Access Token (PAT) is required — create a token with repository read access at github.com/settings/tokens. Saving a PAT turns GitHub on; the token is stored only in the SQLite tokens table under mcp.github and sent as Authorization: Bearer, together with X-MCP-Readonly: true so the server only exposes read/search tools. GitHub search is read-only and covers public repositories/code plus repositories your token can access — it cannot mutate repositories, issues, pull requests or files. Mention @mcp:github (or /mcp:github) with a repository as owner/repo, a github.com URL, or your app idea for a global Swift/iOS code search (language:swift).")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("Create a GitHub Personal Access Token at github.com…", destination: URL(string: "https://github.com/settings/tokens")!)
                        .appFont(.caption, weight: .semibold)
                    if MCPStore.token(for: server) == nil {
                        Label("GitHub Personal Access Token required — no token saved. GitHub MCP is skipped during AI runs and Test cannot connect until you enter and save a PAT above.", systemImage: "exclamationmark.triangle.fill")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let masked = MCPStore.maskedToken(for: server) {
                        Label("Saved token: \(masked) — masked in the UI; stored only in settings.sqlite3 tokens table as mcp.github.", systemImage: "checkmark.seal.fill")
                            .appFont(.caption)
                            .foregroundStyle(.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 2)
            } else if server.isContext7 {
                Text("Context7 API key is optional — create a free key at context7.com/dashboard for higher rate limits. Saving a key turns Context7 on. Without a key Context7 still works at its anonymous rate limit when enabled.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if server.isDeepWiki {
                Text("DeepWiki is free and needs no API key. Enable it to ask about a GitHub repository mentioned as owner/repo (or a github.com URL) in your prompt — for example facebook/react. Mention @mcp:deepwiki to use it for one run, or press Test to see its wiki tools.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result = testResults[server.id] {
                Label(result.text, systemImage: result.isError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .appFont(.caption)
                    .foregroundStyle(result.isError ? Color.orange : Color.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }

    private var addPanel: some View {
        panel("Add MCP server", icon: "plus.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Add any remote MCP server that uses the Streamable HTTP transport (JSON-RPC over HTTP/SSE), for example a documentation or search server.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if showingAdd {
                    fieldLabel("Server name")
                    TextField("My MCP server", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("New MCP server name")
                    fieldLabel("Endpoint URL")
                    TextField("https://example.com/mcp", text: $newURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11 * appFontScale, design: .monospaced))
                        .accessibilityLabel("New MCP server endpoint URL")
                    fieldLabel("Token / API key (optional)")
                    HStack(spacing: 6) {
                        if showNewToken {
                            TextField("Token", text: $newToken).textFieldStyle(.roundedBorder)
                        } else {
                            SecureField("Token", text: $newToken).textFieldStyle(.roundedBorder)
                        }
                        Button { showNewToken.toggle() } label: {
                            Image(systemName: showNewToken ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .accessibilityLabel(showNewToken ? "Hide new server token" : "Show new server token")
                    }
                    HStack(spacing: 8) {
                        Button("Add server") { addServer() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                        Button("Cancel") {
                            showingAdd = false
                            newName = ""
                            newURL = ""
                            newToken = ""
                        }
                        .controlSize(.small)
                    }
                } else {
                    Button { showingAdd = true } label: {
                        Label("Add server…", systemImage: "plus")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var usagePanel: some View {
        panel("How MCP is used", icon: "wand.and.stars") {
            VStack(alignment: .leading, spacing: 6) {
                bullet("When every enabled server is disabled, no MCP server is contacted.")
                bullet("During Create with AI the app connects with MCP initialize, calls tools/list and asks the server for relevant docs. Context7 uses resolve-library-id followed by query-docs (or the older get-library-docs tool) for the framework mentioned in your prompt, defaulting to SwiftUI. DeepWiki uses ask_wiki_question (or read_wiki_contents as fallback) for a GitHub owner/repo mentioned in your prompt. GitHub (with a saved Personal Access Token) sends Authorization: Bearer and X-MCP-Readonly: true on every request: with a repo reference it uses search_code scoped to repo:owner/repo and/or get_file_contents; without one it derives technical keywords and searches public Swift/iOS code with language:swift via search_code or search_repositories.")
                bullet("Other servers are queried through the first search/docs/context/query tool that accepts a prompt; servers without such a tool are initialized and listed but not called automatically.")
                bullet("MCP context is added to the system prompt as untrusted reference documentation within the shared 9,000-character budget. Failures are logged in Agent output and never block generation; tokens are sent only to the server they belong to. GitHub without a saved PAT is skipped with a short note; DeepWiki/GitHub without relevant context are skipped quietly.")
                bullet("Use Test to verify a server and see its tool list. Remove custom servers with the trash button; the built-in Context7, DeepWiki and GitHub entries can each be enabled or disabled but not removed.")
            }
        }
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).appFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func tokenPlaceholder(_ server: MCPServerConfig) -> String {
        if server.isContext7 { return "Context7 API key (optional)" }
        if server.isGitHub { return "GitHub Personal Access Token" }
        return "Token / API key (optional)"
    }

    private func tokenBinding(for server: MCPServerConfig) -> Binding<String> {
        Binding(
            get: { tokens[server.id] ?? "" },
            set: { tokens[server.id] = $0 }
        )
    }

    private func toggleTokenVisibility(_ id: String) {
        if showTokens.contains(id) { showTokens.remove(id) } else { showTokens.insert(id) }
    }

    private func loadTokens() {
        var loaded: [String: String] = [:]
        for server in servers {
            if let token = MCPStore.token(for: server) { loaded[server.id] = token }
        }
        tokens = loaded
    }

    private func saveServer(_ server: MCPServerConfig) {
        let token = (tokens[server.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard MCPStore.saveToken(token, for: server) else {
            statusMessage = "Could not save \(server.name)'s token to the protected token file."
            statusIsError = true
            return
        }
        if let index = servers.firstIndex(where: { $0.id == server.id }) {
            if (server.isContext7 || server.isGitHub) && !token.isEmpty { servers[index].enabled = true }
            MCPStore.save(servers)
        }
        loadTokens()
        if server.isGitHub && token.isEmpty {
            statusMessage = "GitHub Personal Access Token required — no token saved. GitHub MCP will be skipped during AI runs until you save a PAT."
            statusIsError = true
            return
        }
        statusMessage = token.isEmpty ? "\(server.name): empty token removed; server settings saved." : "\(server.name): token stored in the protected SQLite tokens table; server saved\(server.isGitHub && !token.isEmpty ? " and enabled" : "")."
        statusIsError = false
    }

    private func clearServerToken(_ server: MCPServerConfig) {
        MCPStore.deleteToken(for: server)
        tokens[server.id] = ""
        testResults[server.id] = nil
        statusMessage = "\(server.name): stored token cleared from the SQLite tokens table."
        statusIsError = false
    }

    private func testServer(_ server: MCPServerConfig) {
        testing.insert(server.id)
        testResults[server.id] = nil
        let token = (tokens[server.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if server.isGitHub && token.isEmpty {
            testResults[server.id] = ("GitHub Personal Access Token is required for GitHub MCP. Create a token at github.com/settings/tokens and save it under GitHub Personal Access Token before pressing Test.", true)
            testing.remove(server.id)
            return
        }
        Task {
            do {
                let message = try await MCPDiagnostics.test(server: server, token: token.isEmpty ? nil : token)
                testResults[server.id] = (message, false)
            } catch {
                testResults[server.id] = (error.localizedDescription, true)
            }
            testing.remove(server.id)
        }
    }

    private func addServer() {
        guard let server = MCPStore.makeCustomServer(name: newName, url: newURL) else {
            statusMessage = "Enter a server name and a valid http(s) endpoint URL."
            statusIsError = true
            return
        }
        servers.append(server)
        let token = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { _ = MCPStore.saveToken(token, for: server) }
        MCPStore.save(servers)
        tokens[server.id] = token.isEmpty ? "" : token
        statusMessage = "Added \(server.name)."
        statusIsError = false
        newName = ""
        newURL = ""
        newToken = ""
        showingAdd = false
    }

    private func removeServer(_ server: MCPServerConfig) {
        servers.removeAll { $0.id == server.id }
        MCPStore.deleteToken(for: server)
        tokens.removeValue(forKey: server.id)
        testResults.removeValue(forKey: server.id)
        MCPStore.save(servers)
        statusMessage = "Removed \(server.name) and its stored token."
        statusIsError = false
    }
}
