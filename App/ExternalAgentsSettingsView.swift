import SwiftUI

/// External Agents settings tab: create, edit, duplicate, toggle, test and
/// delete local CLI/ACP and local/remote HTTP agent connection profiles. All
/// rows live in the `external_agents` table of settings.sqlite3; optional
/// tokens live in the `tokens` table under `agent.<id>` and are masked in the UI.
@MainActor struct ExternalAgentsSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @State private var agents: [ExternalAgent] = []
    @State private var tokenInputs: [String: String] = [:]
    @State private var showTokenInputs: Set<String> = []
    @State private var testResults: [String: (text: String, isError: Bool)] = [:]
    @State private var testing: Set<String> = []
    @State private var expandedEditors: Set<String> = []
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var addingAgent = false
    @State private var showAgentsHelp = false

    @State private var newName = ""
    @State private var newTransport: ExternalAgentTransport = .cliSubprocess
    @State private var newExecutable = ""
    @State private var newArguments = ""
    @State private var newModel = ""
    @State private var newWorkingDir: ExternalAgentWorkingDirMode = .isolatedTemp
    @State private var newEnabled = false
    @State private var newToken = ""
    @State private var showNewToken = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                externalAgentsGuide
                agentsPanel
                addPanel
                usagePanel
            }
            .padding(18)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task { reload() }
    }

    private func reload() {
        ExternalAgentStore.seedBuiltInsIfNeeded()
        agents = ExternalAgentStore.all()
    }

    private var externalAgentsGuide: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(appAccent)
                    .font(.system(size: 16 * appFontScale, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bring your own agent — optional")
                        .appFont(.callout, weight: .semibold)
                    Text("Use Agent Zero, Hermes, a local CLI/ACP agent or a server you already run instead of an API provider. Enabled agents appear in the per-prompt “Provider & model” picker in Create with AI, Edit with AI and Fix with AI. Built-in API providers work without this.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
            }
            HStack(spacing: 8) {
                agentPill(icon: "checkmark.circle", text: "\(agents.filter(\.enabled).count) of \(agents.count) enabled")
                agentPill(icon: "lock.shield", text: "Tokens masked and stored in SQLite")
                Spacer(minLength: 0)
            }
            DisclosureGroup(isExpanded: $showAgentsHelp) {
                Text("Connect local CLI/ACP agents (Claude Code, OpenCode, Gemini CLI, Aider…), local HTTP agents (Agent Zero, Hermes) or remote agents on a server or VPS (OpenAI-compatible HTTPS endpoint with optional bearer token and custom headers). Enabled agents appear in the “Provider & model for this prompt” picker in Create with AI, Edit with AI and Fix with AI; the exact selected provider or agent is used with no automatic failover. Profiles are stored only in the external_agents table of settings.sqlite3; API/bearer tokens are stored only in the tokens table as agent.<id> and shown masked (last 4 characters).")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            } label: {
                Label("How external agents work", systemImage: "questionmark.circle")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private func agentPill(icon: String, text: String) -> some View {
        Label(text, systemImage: icon)
            .appFont(.caption2, weight: .semibold)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.primary.opacity(0.05), in: Capsule())
    }

    private var agentsPanel: some View {
        panel("External agents", icon: "terminal.fill") {
            VStack(alignment: .leading, spacing: 11) {
                if agents.isEmpty {
                    Text("No external agents saved. Press Add agent… to create one.")
                        .appFont(.caption).foregroundStyle(.secondary)
                }
                ForEach(agents) { agent in
                    agentRow(agent)
                    if agent.id != agents.last?.id { Divider().opacity(0.6) }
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

    private func agentBinding(_ id: String) -> Binding<ExternalAgent>? {
        guard let index = agents.firstIndex(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { agents.first(where: { $0.id == id }) ?? agents[index] },
            set: { agents[index] = $0 }
        )
    }

    private func agentRow(_ agent: ExternalAgent) -> some View {
        let binding = agentBinding(agent.id)
        let expanded = expandedEditors.contains(agent.id)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                Toggle("Enable \(agent.name)", isOn: Binding(
                    get: { agents.first(where: { $0.id == agent.id })?.enabled ?? false },
                    set: { value in
                        if let index = agents.firstIndex(where: { $0.id == agent.id }) {
                            agents[index].enabled = value
                            _ = ExternalAgentStore.save(agents[index])
                            statusMessage = value ? "\(agents[index].name) enabled and available in the prompt picker." : "\(agents[index].name) disabled — hidden from the prompt picker."
                            statusIsError = false
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.name).appFont(.callout, weight: .semibold)
                        Label(agent.transport.shortLabel, systemImage: transportIcon(agent.transport))
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(appAccent)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(appAccent.opacity(0.12), in: Capsule())
                        if agent.builtIn {
                            Text("Built-in")
                                .appFont(.caption2, weight: .semibold)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.primary.opacity(0.08), in: Capsule())
                        }
                    }
                    Text(agent.endpointSummary)
                        .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Text(agent.transport.displayName).appFont(.caption2).foregroundStyle(.secondary)
                        if !agent.trimmedModelOverride.isEmpty {
                            Text("model: \(agent.trimmedModelOverride)").appFont(.caption2).foregroundStyle(.secondary)
                        }
                        Text(ExternalAgentStore.tokenStatus(for: agent)).appFont(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                Button(testing.contains(agent.id) ? "Testing…" : "Test Connection") { testAgent(agent) }
                    .controlSize(.small)
                    .disabled(testing.contains(agent.id))
                    .help("Test this external agent connection")
                Button(expanded ? "Close" : "Edit") {
                    if expanded { expandedEditors.remove(agent.id) } else { expandedEditors.insert(agent.id) }
                }
                .controlSize(.small)
                Button("Duplicate") { duplicate(agent) }
                    .controlSize(.small)
                    .help("Create a disabled editable copy")
                Button(role: .destructive) { delete(agent) } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Delete \(agent.name) and its stored token")
                .accessibilityLabel("Delete \(agent.name)")
            }
            if let result = testResults[agent.id] {
                Label(result.text, systemImage: result.isError ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .appFont(.caption)
                    .foregroundStyle(result.isError ? Color.orange : Color.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let binding, expanded {
                Divider().opacity(0.4)
                VStack(alignment: .leading, spacing: 7) {
                    fieldLabel("Name")
                    TextField("Agent name", text: binding.name).textFieldStyle(.roundedBorder)
                    fieldLabel("Transport")
                    Picker("Transport", selection: binding.transport) {
                        ForEach(ExternalAgentTransport.allCases) { transport in
                            Text(transport.displayName).tag(transport)
                        }
                    }
                    .labelsHidden()
                    fieldLabel(agent.transport.endpointLabel)
                    TextField(
                        agent.transport == .agentZeroBridge
                            ? "http://192.168.188.110:30080"
                            : (agent.transport == .httpEndpoint ? "https://your-server.example/v1/chat/completions" : "claude"),
                        text: binding.executableOrURL
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11 * appFontScale, design: .monospaced))
                    if agent.transport.usesArguments {
                        fieldLabel(agent.transport.argumentsLabel)
                        TextEditor(text: Binding(
                            get: { (agents.first(where: { $0.id == agent.id })?.arguments ?? []).joined(separator: "\n") },
                            set: { text in
                                guard let index = agents.firstIndex(where: { $0.id == agent.id }) else { return }
                                agents[index].arguments = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                            }
                        ))
                        .font(.system(size: 11 * appFontScale, design: .monospaced))
                        .frame(height: 62)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.14)))
                    }
                    fieldLabel("Model override (optional)")
                    TextField("e.g. claude-sonnet-4-20250514 or your endpoint model", text: Binding(
                        get: { agents.first(where: { $0.id == agent.id })?.modelOverride ?? "" },
                        set: { value in
                            guard let index = agents.firstIndex(where: { $0.id == agent.id }) else { return }
                            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                            agents[index].modelOverride = trimmed.isEmpty ? nil : trimmed
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    fieldLabel("Working directory")
                    Picker("Working directory", selection: binding.workingDirMode) {
                        ForEach(ExternalAgentWorkingDirMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    if agent.transport == .cliSubprocess {
                        Text("Model override is passed as --model plus IOSBA_AGENT_MODEL; a saved agent.<id> token is injected as environment variable IOSBA_AGENT_TOKEN (never in logs or arguments).")
                            .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if agent.transport == .acpStdio {
                        Text("ACP agent over stdio — executable plus arguments, e.g. opencode acp or a0lite acp. A0 Lite remote: duplicate this agent (or edit it), set the executable to ssh and the arguments to user@your-server a0lite acp — A0 Lite then runs on the server and its answers stream back through SSH. SSH key login is required (no password prompts).")
                            .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if agent.transport == .httpEndpoint {
                        Text("Remote server or VPS: enter the full https://host/v1/chat/completions URL — or just https://host or https://host/v1 and /v1/chat/completions is filled in. Arguments are extra HTTP headers as Name: Value lines; a saved token is sent as Authorization: Bearer <token>. For a server behind SSH, forward its port first (for example ssh -L 50001:127.0.0.1:50001 user@vps) and use the local URL.")
                            .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    } else if agent.transport == .agentZeroBridge {
                        Text("Paste your Agent Zero address (LAN like http://192.168.188.110:30080, or https://a0.example.com on a VPS — a pasted /v1/chat/completions link is trimmed automatically) and its API token below. iOS Build Assistant starts and stops the little bridge program itself, one per Agent Zero instance; add another agent for a second Agent Zero. Nothing to install or run by hand.")
                            .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    fieldLabel(agent.transport == .agentZeroBridge ? "Agent Zero API token" : "Token / API key (optional)")
                    HStack(spacing: 6) {
                        if showTokenInputs.contains(agent.id) {
                            TextField(tokenPlaceholder(agent), text: tokenBinding(agent.id)).textFieldStyle(.roundedBorder)
                                .font(.system(size: 11 * appFontScale, design: .monospaced))
                        } else {
                            SecureField(tokenPlaceholder(agent), text: tokenBinding(agent.id)).textFieldStyle(.roundedBorder)
                                .font(.system(size: 11 * appFontScale, design: .monospaced))
                        }
                        Button { toggleTokenVisibility(agent.id) } label: {
                            Image(systemName: showTokenInputs.contains(agent.id) ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless).controlSize(.small)
                        Button("Save") { saveRow(agent.id, tokenInput: tokenBinding(agent.id).wrappedValue) }
                            .controlSize(.small)
                            .help("Save this external agent profile and token in settings.sqlite3")
                        if ExternalAgentStore.maskedToken(for: agent) != nil {
                            Button("Clear token") {
                                ExternalAgentStore.deleteToken(for: agent)
                                tokenInputs[agent.id] = ""
                                statusMessage = "\(agent.name): stored token removed."
                                statusIsError = false
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.leading, 4)
            }
        }
        .padding(.vertical, 3)
    }

    private func transportIcon(_ transport: ExternalAgentTransport) -> String {
        switch transport {
        case .cliSubprocess: return "terminal"
        case .acpStdio: return "arrow.left.arrow.right"
        case .httpEndpoint: return "globe"
        case .agentZeroBridge: return "externaldrive.connected.to.line.below"
        }
    }

    private func tokenPlaceholder(_ agent: ExternalAgent) -> String {
        if let masked = ExternalAgentStore.maskedToken(for: agent) {
            return "Stored \(masked) — leave empty to keep"
        }
        return "Optional token / API key"
    }

    private func tokenBinding(_ id: String) -> Binding<String> {
        Binding(get: { tokenInputs[id] ?? "" }, set: { tokenInputs[id] = $0 })
    }

    private func toggleTokenVisibility(_ id: String) {
        if showTokenInputs.contains(id) { showTokenInputs.remove(id) } else { showTokenInputs.insert(id) }
    }

    private func saveRow(_ id: String, tokenInput: String) {
        guard let index = agents.firstIndex(where: { $0.id == id }) else { return }
        if let issue = agents[index].validationError {
            statusMessage = issue
            statusIsError = true
            return
        }
        // A valid agent the user bothers to save should be usable right away:
        // enable it so it shows up in the "Provider & model for this prompt"
        // picker of Create/Edit/Fix with AI instead of staying hidden.
        if !agents[index].enabled {
            agents[index].enabled = true
        }
        guard ExternalAgentStore.save(agents[index]) else {
            statusMessage = "Could not save \(agents[index].name) to settings.sqlite3."
            statusIsError = true
            return
        }
        let trimmed = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if !ExternalAgentStore.saveToken(trimmed, for: agents[index]) {
                statusMessage = "\(agents[index].name): profile saved, but the token could not be stored in the protected SQLite tokens table."
                statusIsError = true
                return
            }
            tokenInputs[id] = ""
        }
        reload()
        statusMessage = "\(agents[index].name) saved and enabled — available in the “Provider & model for this prompt” picker of Create with AI, Edit with AI and Fix with AI. Token: \(ExternalAgentStore.tokenStatus(for: agents[index]))."
        statusIsError = false
    }

    private func testAgent(_ agent: ExternalAgent) {
        testing.insert(agent.id)
        testResults[agent.id] = nil
        let candidate = agents.first(where: { $0.id == agent.id }) ?? agent
        Task {
            do {
                var testCandidate = candidate
                testCandidate.enabled = true
                let message = try await ExternalAgentRunner.testConnection(agent: testCandidate)
                testResults[agent.id] = (message, false)
            } catch {
                testResults[agent.id] = (error.localizedDescription, true)
            }
            testing.remove(agent.id)
        }
    }

    private func duplicate(_ agent: ExternalAgent) {
        let copy = ExternalAgentStore.duplicate(agent)
        reload()
        expandedEditors.insert(copy.id)
        statusMessage = "Duplicated \(agent.name) as \(copy.name) (disabled). Token is not copied."
        statusIsError = false
    }

    private func delete(_ agent: ExternalAgent) {
        _ = ExternalAgentStore.delete(id: agent.id)
        tokenInputs.removeValue(forKey: agent.id)
        testResults.removeValue(forKey: agent.id)
        reload()
        statusMessage = "Deleted \(agent.name) and its stored token."
        statusIsError = false
    }

    private var addPanel: some View {
        panel("Add external agent", icon: "plus.circle") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Easiest: Agent Zero — choose Transport “Agent Zero (bridge started by the app)”, paste your Agent Zero address (e.g. http://192.168.188.110:30080) and its API token; the app runs the bridge itself and you can add one agent per Agent Zero instance. Hermes needs no bridge: its OpenAI-compatible API server connects directly — Transport “HTTP / SSE agent”, URL http://127.0.0.1:8642/v1/chat/completions, token = your Hermes API_SERVER_KEY. Also built in: A0 Lite (installed locally with curl -LsSf https://a0lite.agent-zero.ai/install.sh | sh or pip install a0lite, then executable a0lite, argument acp — for a remote server set the executable to ssh and the arguments to user@your-server a0lite acp), local CLI subprocess (Claude Code, Gemini CLI, Aider…), ACP stdio agents (OpenCode) and remote server / VPS agents at any OpenAI-compatible https:// endpoint.")
                    .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if addingAgent {
                    fieldLabel("Name")
                    TextField("My external agent", text: $newName).textFieldStyle(.roundedBorder)
                    fieldLabel("Transport")
                    Picker("Transport", selection: $newTransport) {
                        ForEach(ExternalAgentTransport.allCases) { transport in
                            Text(transport.displayName).tag(transport)
                        }
                    }
                    .labelsHidden()
                    fieldLabel(newTransport.endpointLabel)
                    TextField(
                        newTransport == .agentZeroBridge
                            ? "http://192.168.188.110:30080"
                            : (newTransport == .httpEndpoint ? "https://your-server.example/v1/chat/completions" : (newTransport == .acpStdio ? "opencode" : "claude")),
                        text: $newExecutable
                    )
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11 * appFontScale, design: .monospaced))
                    if newTransport.usesArguments {
                        fieldLabel(newTransport.argumentsLabel)
                        TextEditor(text: $newArguments)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .frame(height: 62)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.14)))
                    }
                    fieldLabel("Model override (optional)")
                    TextField("Model identifier", text: $newModel).textFieldStyle(.roundedBorder)
                    fieldLabel("Working directory")
                    Picker("Working directory", selection: $newWorkingDir) {
                        ForEach(ExternalAgentWorkingDirMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    Toggle("Enable immediately (adds it to the prompt picker)", isOn: $newEnabled)
                        .toggleStyle(.checkbox).controlSize(.small)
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
                        .buttonStyle(.borderless).controlSize(.small)
                    }
                    HStack(spacing: 8) {
                        Button("Add agent") { addAgent() }
                            .buttonStyle(.borderedProminent).controlSize(.small)
                            .tint(Color.accentColor)
                        Button("Cancel") {
                            addingAgent = false
                            newName = ""; newExecutable = ""; newArguments = ""; newModel = ""; newToken = ""
                        }.controlSize(.small)
                    }
                } else {
                    Button { addingAgent = true } label: {
                        Label("Add agent…", systemImage: "plus")
                    }.controlSize(.small)
                }
            }
        }
    }

    private var usagePanel: some View {
        panel("How external agents run", icon: "wand.and.stars") {
            VStack(alignment: .leading, spacing: 6) {
                bullet("Agent Zero: enter only the Agent Zero URL and its API token. The app starts a small bridge program (bundled with the app) for each Agent Zero instance, checks it with Test Connection and stops everything when the app quits. Add one agent per Agent Zero server (LAN or VPS); the address can be a bare host:port or a pasted chat-completions link.")
                bullet("Hermes: connect directly with the HTTP / SSE transport — Hermes ships an OpenAI-compatible API server (default http://127.0.0.1:8642/v1, token = API_SERVER_KEY). No bridge needed.")
                bullet("CLI subprocess: the saved executable and arguments run via Process; the combined prompt (system contract, active Skills instructions, selected permissions and ===FILE: path=== output format) is written to stdin. Output streams to Live agent output and Stop cancels/terminates the process.")
                bullet("ACP (stdio): JSON-RPC 2.0 initialize → session/new → session/prompt over stdin/stdout; streamed session/update chunks appear in Live agent output. Works with OpenCode (`opencode acp`) and A0 Lite (`a0lite acp`, installed with its own installer or pip — A0 Lite is a standalone terminal agent with its own model settings).")
                bullet("HTTP / SSE (local or remote VPS): OpenAI-compatible /chat/completions request with stream:true; base URLs are normalized to /v1/chat/completions. SSE deltas are accumulated and streamed to Live agent output. The optional token is sent as Authorization: Bearer <token>; custom headers go in the arguments field. Remote calls use the app's normal HTTPS URLSession (use https:// for internet servers).")
                bullet("Responses go through the same validation as built-in providers: ===FILE: path=== blocks are parsed, swiftc -parse is run with one correction turn on syntax errors, files are written, XcodeGen regenerates the project and project files are synced into settings.sqlite3 (projects / project_files).")
                bullet("Only enabled external agents appear in the “Provider & model for this prompt” picker. Profiles/endpoints are stored in the external_agents table; tokens only in the tokens table under agent.<id>.")
            }
        }
    }

    private func addAgent() {
        let args = newArguments.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let agent = ExternalAgentStore.makeCustom(
            name: newName,
            transport: newTransport,
            executableOrURL: newExecutable,
            arguments: args,
            modelOverride: newModel,
            workingDirMode: newWorkingDir,
            enabled: newEnabled
        ) else {
            statusMessage = "Enter a name for the new external agent."
            statusIsError = true
            return
        }
        if let issue = agent.validationError {
            statusMessage = issue
            statusIsError = true
            return
        }
        guard ExternalAgentStore.save(agent) else {
            statusMessage = "Could not save the external agent to settings.sqlite3."
            statusIsError = true
            return
        }
        let token = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { _ = ExternalAgentStore.saveToken(token, for: agent) }
        expandedEditors.insert(agent.id)
        newName = ""; newExecutable = ""; newArguments = ""; newModel = ""; newToken = ""; newEnabled = false
        addingAgent = false
        reload()
        statusMessage = "Added \(agent.name) to settings.sqlite3."
        statusIsError = false
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).appFont(.headline, weight: .semibold)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text("•").foregroundStyle(.secondary)
            Text(text).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
