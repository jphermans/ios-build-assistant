import SwiftUI
import AppKit

/// MCP Servers settings tab: built-in Context7 (optional API key), DeepWiki
/// (keyless) and GitHub (Personal Access Token required) presets, plus
/// user-added remote Streamable HTTP servers and on-demand local stdio
/// command servers (spawned only for Test or an AI run, then terminated).
@MainActor struct MCPSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @State private var servers: [MCPServerConfig] = MCPStore.load()
    @State private var tokens: [String: String] = [:]
    @State private var showTokens: Set<String> = []
    @State private var testResults: [String: (text: String, isError: Bool)] = [:]
    @State private var testing: Set<String> = []
    @State private var signingIn: Set<String> = []
    @State private var useMCP = MCPStore.useDuringGeneration
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var showingAdd = false
    @State private var editingServerID: String?
    @State private var newTransport: MCPTransport = .http
    @State private var newName = ""
    @State private var newURL = ""
    @State private var newCommand = ""
    @State private var newArguments = ""
    @State private var newEnvironment = ""
    @State private var newToken = ""
    @State private var showNewToken = false
    @State private var selectedPreset: MCPLocalPreset?
    @State private var selectedFolderPath = ""
    @State private var xcodePresetAvailable: Bool?
    @State private var xcodePresetNote = ""
    @State private var showMCPHelp = false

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
        .task {
            loadTokens()
            await checkXcodePresetAvailability()
            if ProcessInfo.processInfo.environment["IOSBA_DEMO_MCP_STDIO"] == "1" {
                if !servers.contains(where: { $0.id == "demo-local-xcode" }) {
                    servers.append(MCPServerConfig(id: "demo-local-xcode", name: "Apple Xcode", enabled: true, builtIn: false, transport: .stdio, command: "xcrun", arguments: ["mcpbridge"]))
                }
                beginAdd()
                applyPreset(.filesystem)
                selectedFolderPath = "/Users/Shared/ReferenceDesign"
                newArguments = MCPLocalPreset.filesystem.arguments(folder: selectedFolderPath).joined(separator: "\n")
            }
        }
        .onChange(of: useMCP) { _, value in
            MCPStore.setUseDuringGeneration(value)
            statusMessage = value ? "MCP servers will be used during AI runs." : "MCP servers are turned off for AI runs."
            statusIsError = false
        }
    }

    private var mcpEnabledCount: Int { servers.filter(\.enabled).count }
    private var stdioCount: Int { servers.filter(\.isStdio).count }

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
                    Text("MCP lets the coding agent look up fresh framework docs, project files and code for one prompt. Use remote HTTP servers or local command (stdio) servers — local commands start only during an AI run or Test and are stopped immediately afterwards.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                mcpPill(icon: "checkmark.circle", text: "\(mcpEnabledCount) of \(servers.count) servers enabled")
                if stdioCount > 0 {
                    mcpPill(icon: "terminal", text: "\(stdioCount) local stdio on demand")
                }
                mcpPill(icon: "sparkles", text: useMCP ? "Used in prompts: On" : "Used in prompts: Off")
                Spacer(minLength: 0)
            }
            DisclosureGroup(isExpanded: $showMCPHelp) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("MCP (Model Context Protocol) servers give the coding agent up-to-date documentation and context. Enabled servers are queried automatically during Create with AI, Edit with AI and Fix with AI when useful — Context7 resolves the framework (SwiftUI, SwiftData, Charts, MapKit…), DeepWiki answers questions about a GitHub repository mentioned as owner/repo, and GitHub (with a Personal Access Token) searches code/repositories or reads file contents from GitHub. Each server can be enabled or disabled independently. Optionally, **Allow agent to call … tools** lets the built-in agent call that server's tools directly: read-only tools run automatically, while mutating or shell-like tools show an approval sheet first. Off keeps the server context-only. Tokens are stored in the protected owner-only SQLite tokens table, never in UserDefaults, project files, drafts or logs.")
                    Text("Local Command (stdio) servers run a command on this Mac — Apple Xcode (xcrun mcpbridge), Local Filesystem, Local Git or any custom command — using JSON-RPC over stdin/stdout. They are launched only for Test or while gathering context for one AI run and are terminated immediately when that query finishes, so no background MCP service is left running. Environment variable values are passed only to the child process and are never logged; project drafts omit secret-looking environment keys and values.")
                }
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
                Toggle("Use enabled MCP servers during AI runs", isOn: $useMCP)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                if !useMCP && servers.contains(where: { $0.allowAgentTools && $0.enabled }) {
                    Label("Master MCP switch is off — turn it on to let the agent call the enabled servers' tools.", systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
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
                statusMessage = newValue ? "\(server.name) enabled for AI runs." : "\(server.name) disabled."
                statusIsError = false
            }
        )
        let agentToolsBinding = Binding<Bool>(
            get: { servers.first(where: { $0.id == server.id })?.allowAgentTools ?? server.allowAgentTools },
            set: { newValue in
                guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
                servers[index].allowAgentTools = newValue
                MCPStore.save(servers)
                statusMessage = newValue
                    ? "\(server.name): the AI agent may call this server's tools. Read-only tools run automatically; mutating tools ask first."
                    : "\(server.name): agent tool calls disabled — MCP stays context-only."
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
                        Text(server.transport.badge)
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.primary.opacity(0.07), in: Capsule())
                        if server.builtIn {
                            Text("Built-in")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(appAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(appAccent.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(server.endpointSummary)
                        .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    if server.isStdio {
                        Text("On demand — starts for an AI run or Test and stops immediately afterwards. No background process stays running.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 4)
                Button(testing.contains(server.id) ? "Testing…" : "Test") { testServer(server) }
                    .controlSize(.small)
                    .disabled(testing.contains(server.id))
                    .help(server.isStdio
                          ? "Start this local command, run MCP initialize + tools/list, report its tools, then terminate the process immediately"
                          : "Connect with MCP initialize + tools/list and report the server's tools")
                if !server.builtIn {
                    Button { beginEdit(server) } label: {
                        Image(systemName: "pencil")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Edit \(server.name) settings")
                    .accessibilityLabel("Edit \(server.name)")
                    Button(role: .destructive) { removeServer(server) } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Remove \(server.name) and its stored token")
                    .accessibilityLabel("Remove \(server.name)")
                }
            }
            HStack(spacing: 8) {
                Toggle("Allow agent to call \(server.name) tools", isOn: agentToolsBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!server.enabled)
                    .help("Let the built-in coding agent call tools exposed by this MCP server. Read-only tools run automatically; write/delete/shell-like tools ask for approval. Off keeps this server context-only.")
                if server.allowAgentTools && server.enabled {
                    Text("Agent tools on · read-only auto · mutating asks first")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                } else if server.allowAgentTools && !server.enabled {
                    Text("Enable this server to use its tools")
                        .appFont(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            .padding(.leading, 2)
            if server.allowAgentTools && server.enabled {
                Text("The built-in agent can call this server's tools during Create, Edit and Fix with AI. Read-only tools (list/read/search/status) run automatically; mutating or shell-like tools show the approval sheet with Allow Once / Always Allow This Server in This Project / Deny. Local stdio processes start only while the run needs them and stop immediately afterwards.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 2)
            }
            if !server.isDeepWiki && !server.isStdio {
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
            if !server.isDeepWiki && !server.isStdio {
                HStack(spacing: 8) {
                    if signingIn.contains(server.id) {
                        ProgressView().controlSize(.mini)
                        Text("Waiting for browser sign-in…").appFont(.caption).foregroundStyle(.secondary)
                    } else if MCPOAuthStore.hasTokens(serverID: server.id) {
                        Label("Signed in with OAuth 2.1 (PKCE)", systemImage: "checkmark.shield.fill")
                            .appFont(.caption, weight: .semibold)
                            .foregroundStyle(.green)
                        Button("Sign Out") {
                            MCPOAuth.signOut(serverID: server.id)
                            statusMessage = "Signed out of \(server.name); its OAuth tokens were removed."
                            statusIsError = false
                            signingIn.remove(server.id)
                        }
                        .controlSize(.small)
                        .help("Remove the stored OAuth access and refresh tokens for \(server.name)")
                    } else {
                        Button("Sign in with OAuth…") { signInOAuth(server) }
                            .controlSize(.small)
                            .disabled(!server.enabled)
                            .help("Discover the server's OAuth metadata, open the sign-in page in your browser with a loopback redirect and store the tokens for \(server.name)")
                        Text("or paste a static Bearer token below").appFont(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 2)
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
            } else if server.isGodot {
                let godotPath = server.environment["GODOT_PATH"] ?? MCPStore.resolvedGodotPath()
                let godotExists = FileManager.default.isExecutableFile(atPath: godotPath)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Godot MCP runs the @coding-solo/godot-mcp server on demand through npx (`npx -y @coding-solo/godot-mcp`) for Godot 4 Editor/documentation tools and project automation. It is off by default (opt-in); enable it and switch on Allow agent to call tools for Godot projects, or mention @mcp:godot in a prompt for one run. Press Test to run initialize + tools/list; the process is stopped immediately afterwards.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Label("GODOT_PATH: \(godotPath)", systemImage: godotExists ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .appFont(.caption, weight: .semibold)
                        .foregroundStyle(godotExists ? Color.green : Color.orange)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if !godotExists {
                        Text("Godot 4 was not found at the configured GODOT_PATH. Install Godot 4.3+ (Standard edition) into /Applications/Godot.app or with `brew install --cask godot`, then reopen Settings → MCP so the path refreshes automatically. Node.js/npx is required for the npx command.")
                            .appFont(.caption2)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Node.js/npx is required to launch @coding-solo/godot-mcp. iOS export templates are only needed for building — the MCP server itself works without them.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.leading, 2)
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
        panel("Add MCP server", icon: "plus.circle", defaultExpanded: false) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Add a remote Streamable HTTP MCP server, or a local command (stdio) server that runs only during an AI run or Test and closes immediately afterwards.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if showingAdd {
                    Text(editingServerID == nil ? "Add server" : "Edit server")
                        .appFont(.callout, weight: .semibold)
                    fieldLabel("Transport")
                    Picker("Transport", selection: $newTransport) {
                        ForEach(MCPTransport.allCases) { transport in
                            Text(transport.title).tag(transport)
                        }
                    }
                    .pickerStyle(.segmented)
                    .tint(Color.accentColor)
                    .labelsHidden()
                    .accessibilityLabel("MCP server transport")
                    if newTransport == .stdio {
                        stdioPresetsRow
                        fieldLabel("Server name")
                        TextField("Local Filesystem", text: $newName)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("New local MCP server name")
                        fieldLabel("Command")
                        TextField("npx", text: $newCommand)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .accessibilityLabel("Local MCP server command")
                        Text("Use a command such as xcrun, npx, uvx or an absolute path. The app resolves /opt/homebrew/bin, /usr/local/bin, /usr/bin, /bin and ~/.local/bin even when launched from Finder.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        fieldLabel("Arguments")
                        TextEditor(text: $newArguments)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .frame(minHeight: 58, maxHeight: 86)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                            .accessibilityLabel("Local MCP server arguments")
                        Text("One argument per line (recommended for paths with spaces), or space-separated with optional quotes.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        fieldLabel("Environment Variables (optional)")
                        TextEditor(text: $newEnvironment)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .frame(minHeight: 46, maxHeight: 72)
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                            .accessibilityLabel("Local MCP server environment variables")
                        Text("One KEY=VALUE per line. Values are passed only to the local process, never logged, and secret-looking keys are omitted from project drafts and autosave.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .top, spacing: 7) {
                            Image(systemName: "bolt.horizontal.circle")
                                .foregroundStyle(appAccent)
                                .appFont(.caption)
                            Text("Local servers run on demand only: the command is started for Test or while gathering reference context for an AI run and is terminated immediately afterwards. No background service is left running.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
                    } else {
                        fieldLabel("Server name")
                        TextField("My MCP server", text: $newName)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(editingServerID == nil ? "New MCP server name" : "Edit MCP server name")
                        fieldLabel("Endpoint URL")
                        TextField("https://example.com/mcp", text: $newURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .accessibilityLabel(editingServerID == nil ? "New MCP server endpoint URL" : "Edit MCP server endpoint URL")
                        if editingServerID == nil {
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
                        } else {
                            Text("Token changes are saved from the server card above after editing.")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 8) {
                        Button(editingServerID == nil ? "Add server" : "Save changes") { saveAddForm() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                            .controlSize(.small)
                        Button("Cancel") { cancelAddForm() }
                            .controlSize(.small)
                    }
                } else {
                    Button { beginAdd() } label: {
                        Label("Add server…", systemImage: "plus")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var stdioPresetsRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("1-Click Local Presets")
            HStack(spacing: 6) {
                presetButton(.appleXcode)
                presetButton(.filesystem)
                presetButton(.git)
            }
            if let preset = selectedPreset, preset.needsFolder {
                HStack(spacing: 6) {
                    Text(selectedFolderPath.isEmpty ? "No folder chosen" : selectedFolderPath)
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button("Choose Folder…") { choosePresetFolder(for: preset) }
                        .controlSize(.small)
                        .help(preset == .git ? "Choose the Git repository folder for mcp-server-git" : "Choose an existing reference project or design-system folder for the filesystem server")
                }
            }
            if selectedPreset == .appleXcode || (newCommand.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "xcrun" && newArguments.lowercased().contains("mcpbridge")) {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: xcodePresetAvailable == false ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(xcodePresetAvailable == false ? Color.orange : Color.green)
                        .appFont(.caption2)
                    Text(xcodePresetNote.isEmpty ? "Checking Xcode 26+ MCP bridge availability…" : xcodePresetNote)
                        .appFont(.caption2)
                        .foregroundStyle(xcodePresetAvailable == false ? Color.orange : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let preset = selectedPreset {
                Text(preset.note)
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func presetButton(_ preset: MCPLocalPreset) -> some View {
        Button {
            applyPreset(preset)
        } label: {
            Label(preset.title, systemImage: preset == .appleXcode ? "hammer" : (preset == .filesystem ? "folder" : (preset == .git ? "arrow.triangle.branch" : "lightbulb")))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .controlSize(.small)
        .help(preset.note)
    }

    private var usagePanel: some View {
        panel("How MCP is used", icon: "wand.and.stars", defaultExpanded: false) {
            VStack(alignment: .leading, spacing: 6) {
                bullet("When every enabled server is disabled, no MCP server is contacted.")
                bullet("During Create with AI, Edit with AI and Fix with AI the app connects with MCP initialize, sends notifications/initialized, calls tools/list and asks the server for relevant context. Context7 uses resolve-library-id followed by query-docs (or the older get-library-docs tool) for the framework mentioned in your prompt, defaulting to SwiftUI. DeepWiki uses ask_wiki_question (or read_wiki_contents as fallback) for a GitHub owner/repo mentioned in your prompt. GitHub (with a saved Personal Access Token) sends Authorization: Bearer and X-MCP-Readonly: true on every request: with a repo reference it uses search_code scoped to repo:owner/repo and/or get_file_contents; without one it derives technical keywords and searches public Swift/iOS code with language:swift via search_code or search_repositories.")
                bullet("Local stdio servers run on demand only. Apple Xcode (xcrun mcpbridge) queries documentation, symbol, project search and read tools matching keywords from your prompt; Filesystem, Git and generic servers call the first read-only search/docs/list/read tool that accepts the prompt or their configured folder/repository. Mutating, build and write tools are never called automatically.")
                bullet("The local process is launched only for Test or one context query, with a 20-second per-request timeout, and is terminated immediately afterwards (including when you press Stop). stderr is captured only for error diagnostics; environment values are never logged and secret-looking environment keys are omitted from project drafts and autosave.")
                bullet("Other remote servers are queried through the first search/docs/context/query tool that accepts a prompt; servers without such a tool are initialized and listed but not called automatically.")
                bullet("MCP context is added to the system prompt as untrusted reference documentation within the shared 9,000-character budget. Failures are logged in Agent output and never block generation; tokens are sent only to the server they belong to. GitHub without a saved PAT is skipped with a short note; DeepWiki/GitHub without relevant context are skipped quietly.")
                bullet("Use Test to verify a server and see its tool list — for stdio servers Test starts the command, runs initialize + tools/list, shows the tools and stops the process. Remove custom servers with the trash button and edit custom HTTP/stdio servers with the pencil button. The built-in Context7, DeepWiki, GitHub, Sequential Thinking and Godot MCP entries can each be enabled or disabled but not removed. Sequential Thinking runs the official npx package on demand only; Godot MCP runs @coding-solo/godot-mcp through npx with GODOT_PATH resolved to the detected Godot binary.")
            }
        }
    }

    private func panel<Content: View>(_ title: String, icon: String, defaultExpanded: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        SettingsFoldPanel(
            foldID: "mcp.\(SettingsFold.slug(title))",
            title: title,
            icon: icon,
            headerStyle: .headline,
            defaultExpanded: defaultExpanded,
            padding: 14,
            radius: 12,
            surfaceOpacity: 0.042,
            strokeOpacity: 0.09,
            content: content
        )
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

    private func signInOAuth(_ server: MCPServerConfig) {
        guard let url = URL(string: server.url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            statusMessage = "Enter a valid MCP server URL before signing in."
            statusIsError = true
            return
        }
        _ = url
        signingIn.insert(server.id)
        statusMessage = "Opening the browser for \(server.name) OAuth sign-in…"
        statusIsError = false
        Task { @MainActor in
            do {
                _ = try await MCPOAuth.signIn(server: server)
                statusMessage = "Signed in to \(server.name) with OAuth. Press Test to verify the connection."
                statusIsError = false
            } catch {
                statusMessage = "OAuth sign-in failed for \(server.name): \(error.localizedDescription)"
                statusIsError = true
            }
            signingIn.remove(server.id)
        }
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

    // MARK: Add / edit form

    private func beginAdd() {
        editingServerID = nil
        newTransport = .http
        newName = ""
        newURL = ""
        newCommand = ""
        newArguments = ""
        newEnvironment = ""
        newToken = ""
        selectedPreset = nil
        selectedFolderPath = ""
        showingAdd = true
        statusMessage = nil
    }

    private func beginEdit(_ server: MCPServerConfig) {
        guard !server.builtIn else { return }
        editingServerID = server.id
        newTransport = server.transport
        newName = server.name
        newURL = server.url
        newCommand = server.command
        newArguments = server.arguments.joined(separator: "\n")
        newEnvironment = server.environment.keys.sorted().map { "\($0)=\(server.environment[$0] ?? "")" }.joined(separator: "\n")
        newToken = ""
        selectedPreset = nil
        selectedFolderPath = ""
        showingAdd = true
        statusMessage = nil
    }

    private func cancelAddForm() {
        showingAdd = false
        editingServerID = nil
        newTransport = .http
        newName = ""
        newURL = ""
        newCommand = ""
        newArguments = ""
        newEnvironment = ""
        newToken = ""
        selectedPreset = nil
        selectedFolderPath = ""
    }

    private func applyPreset(_ preset: MCPLocalPreset) {
        selectedPreset = preset
        newTransport = .stdio
        newName = preset.defaultName
        newCommand = preset.command
        selectedFolderPath = ""
        newArguments = preset.arguments(folder: nil).joined(separator: "\n")
        newEnvironment = ""
        if preset == .appleXcode {
            Task { await checkXcodePresetAvailability() }
        }
    }

    private func choosePresetFolder(for preset: MCPLocalPreset) {
        let panel = NSOpenPanel()
        panel.title = preset == .git ? "Choose Git Repository Folder" : "Choose Filesystem Root Folder"
        panel.message = preset == .git ? "Choose the repository mcp-server-git should expose" : "Choose an existing reference project or design-system folder"
        panel.prompt = "Choose"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        selectedFolderPath = url.path
        newArguments = preset.arguments(folder: url.path).joined(separator: "\n")
    }

    private func checkXcodePresetAvailability() async {
        let result = await Task.detached(priority: .utility) { MCPLocalPreset.appleXcodeAvailability() }.value
        xcodePresetAvailable = result.available
        xcodePresetNote = result.message
    }

    private func saveAddForm() {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            statusMessage = "Enter a server name."
            statusIsError = true
            return
        }
        if newTransport == .stdio {
            if let preset = selectedPreset, preset.needsFolder, selectedFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                statusMessage = "Choose a folder for \(preset.title) before adding the server."
                statusIsError = true
                return
            }
            let command = newCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            let arguments = MCPStore.parseArguments(newArguments)
            guard !command.isEmpty else {
                statusMessage = "Enter the command to run for this local stdio server (for example xcrun, npx or uvx)."
                statusIsError = true
                return
            }
            let environment = MCPStore.parseEnvironment(newEnvironment)
            if let editingID = editingServerID, let index = servers.firstIndex(where: { $0.id == editingID }) {
                servers[index].name = trimmedName
                servers[index].transport = .stdio
                servers[index].command = command
                servers[index].arguments = arguments
                servers[index].environment = environment
                servers[index].url = ""
                MCPStore.save(servers)
                statusMessage = "Updated \(trimmedName) (local stdio). The command runs only during an AI run or Test."
                statusIsError = false
            } else {
                guard let server = MCPStore.makeCustomStdioServer(name: trimmedName, command: command, arguments: arguments, environment: environment) else {
                    statusMessage = "Enter a valid server name and command."
                    statusIsError = true
                    return
                }
                servers.append(server)
                MCPStore.save(servers)
                statusMessage = "Added \(server.name) (local stdio). It starts on demand during an AI run or Test and stops immediately afterwards."
                statusIsError = false
            }
            cancelAddForm()
            return
        }
        let trimmedURL = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editingID = editingServerID, let index = servers.firstIndex(where: { $0.id == editingID }) {
            guard let parsed = URL(string: trimmedURL), let scheme = parsed.scheme?.lowercased(),
                  ["http", "https"].contains(scheme), let host = parsed.host, !host.isEmpty else {
                statusMessage = "Enter a valid http(s) endpoint URL."
                statusIsError = true
                return
            }
            servers[index].name = trimmedName
            servers[index].url = trimmedURL
            servers[index].transport = .http
            MCPStore.save(servers)
            statusMessage = "Updated \(trimmedName)."
            statusIsError = false
            cancelAddForm()
            return
        }
        guard let server = MCPStore.makeCustomServer(name: trimmedName, url: trimmedURL) else {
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
        cancelAddForm()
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
