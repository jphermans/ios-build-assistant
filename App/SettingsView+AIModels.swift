import SwiftUI
import AppKit

// Moved from SettingsView.swift — same type, split for maintainability.
extension SettingsView {
    /// True when the endpoint currently edited above (or its provider default)
    /// points at this Mac — Ollama, LM Studio and other local model servers.
    /// The model picker then tags every model with "localhost".
    var pickerEndpointIsLocalhost: Bool {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return AIProfile.isLocalhostBase(trimmed.isEmpty ? provider.defaultBaseURL : trimmed)
    }

    /// The local endpoint to probe ("" when the selected endpoint is remote).
    var localServerProbeKey: String {
        guard pickerEndpointIsLocalhost else { return "" }
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return AIProfile.normalizedBase(trimmed.isEmpty ? provider.defaultBaseURL : trimmed)
    }

    /// Checks whether the selected localhost server (Ollama, LM Studio…) is
    /// actually running, so selecting a local model reports a stopped server
    /// immediately instead of failing at the next AI request.
    func probeLocalServer() async {
        let key = localServerProbeKey
        guard !key.isEmpty else {
            localServerRunning = nil
            return
        }
        localServerRunning = nil
        let running = await LocalModelServer.isRunning(baseURL: key)
        if localServerProbeKey == key { localServerRunning = running }
    }

    var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    var trimmedModelInput: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }

    var canTest: Bool { !testing && currentSettings.validationError(token: trimmedKey) == nil }

    var showsTestButton: Bool { !trimmedKey.isEmpty || !provider.requiresKey }

    var testButtonTitle: String {
        if provider == .codex { return "Check Codex CLI" }
        if provider.requiresKey { return "Test Token" }
        return trimmedKey.isEmpty ? "Test Endpoint" : "Test Token"
    }

    var providerBinding: Binding<AIProviderKind> {
        Binding(get: { provider }, set: { selectProvider($0) })
    }

    // MARK: - AI Settings: explicit provider/model choices

    func aiCard<Content: View>(_ title: String, icon: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 20 * appFontScale, weight: .semibold))
                Text(title).font(.system(size: 19 * appFontScale, weight: .bold))
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
    }

    func aiLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14.5 * appFontScale, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.86))
    }

    func aiBody(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.86))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
    }

    func aiCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.68))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(1.5)
    }

    var aiProviderCard: some View {
        aiCard("AI provider & model", icon: "cpu.fill", tint: .blue) {
            VStack(alignment: .leading, spacing: 11) {
                aiBody("Fill in any provider and model, then press Save. Saved combinations appear under “Saved provider & model choices” and in the prompt picker, where you choose which provider and model to use for each prompt. There is no automatic routing, no failover and no FreeLLMAPI catalog — exactly the model you choose is called.")
                aiCaption("Free-tier models are still available: providers that publish free pricing or free models are shown with a FREE badge and can be chosen like any other model.")
                aiLabel("Provider")
                Picker("Provider", selection: providerBinding) {
                    ForEach(AIProviderKind.allCases.sorted { $0.rawValue.localizedCaseInsensitiveCompare($1.rawValue) == .orderedAscending }) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .accessibilityLabel("Provider")
                aiLabel("Compatible providers")
                Menu {
                    ForEach(CompatibleProviderPreset.allCases) { preset in
                        Button("\(preset.rawValue) — \(preset.standardBaseURL)") {
                            chooseCompatiblePreset(preset)
                        }
                    }
                    if !compatibleProviders.isEmpty {
                        Divider()
                        ForEach(compatibleProviders) { saved in
                            Button("\(saved.displayName) · \(saved.normalizedBaseURL)") {
                                chooseSavedCompatibleProvider(saved)
                            }
                        }
                    }
                } label: {
                    Label(compatibleProviders.isEmpty
                          ? "Choose LM Studio, Ollama…"
                          : "Choose LM Studio, Ollama or a saved compatible provider",
                          systemImage: "server.rack")
                }
                .controlSize(.regular)
                .fixedSize()
                .help("LM Studio and Ollama get their standard endpoint filled in; saved compatible providers are filled in with their model and key")
                aiCaption("Choosing LM Studio or Ollama fills in the standard endpoint (http://localhost:1234/v1 and http://localhost:11434/v1) and saves it into the compatible-providers list, so it can be chosen here and with Use with AI afterwards. Every compatible endpoint you save is added to the list, and you can add more under “OpenAI-compatible providers”.")
                if provider == .codex {
                    aiLabel("Codex CLI status")
                    Text(CodexOAuth.isConnected() ? CodexOAuth.status().summary : CodexCLI.status().summary)
                        .appFont(.caption)
                        .foregroundStyle((CodexOAuth.isConnected() || CodexCLI.status().ready) ? Color.green : Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else {
                    aiLabel(provider == .custom ? "Base URL" : "Base URL (optional override)")
                    TextField(provider.defaultBaseURL, text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 15 * appFontScale))
                        .accessibilityLabel("Base URL")
                        .focused($focusedField, equals: .baseURL)
                        .onSubmit { loadModels(settings: currentSettings, token: trimmedKey, current: model, forceRefresh: true) }
                }
                aiLabel("Model")
                HStack(spacing: 6) {
                    TextField(modelPlaceholder, text: $model)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 15 * appFontScale, design: .monospaced))
                        .accessibilityLabel("Model")
                        .focused($focusedField, equals: .model)
                    Button { showingModelPicker = true } label: {
                        Label("Browse…", systemImage: "list.bullet")
                    }
                    .controlSize(.regular)
                    .disabled(models.isEmpty)
                    .help(models.isEmpty ? "Press Refresh Models to load this provider's models" : "Search the \(models.count) models loaded from \(provider.rawValue)")
                    .popover(isPresented: $showingModelPicker, arrowEdge: .bottom) { modelPickerPopover }
                }
                aiModelStatusRow
                aiCaption("Model lists are cached in the settings SQLite database settings.sqlite3 (0600); opening AI Settings reads this cache instantly and starts no network request. Press Refresh Models to sync this provider. You can also type a model ID directly.")
                Divider().opacity(0.45)
                aiLabel("API key for \(provider.rawValue)")
                if let keyURL = provider.apiKeyURL {
                    Link(destination: keyURL) {
                        Label("Get a \(provider.rawValue) API key here ↗", systemImage: "arrow.up.right.square")
                            .font(.system(size: 14.5 * appFontScale, weight: .semibold))
                    }
                    .foregroundStyle(appAccent)
                    .help("Open the official \(provider.rawValue) page to create or copy your API key: \(keyURL.absoluteString)")
                } else {
                    aiCaption("Custom endpoint — no provider key page. Enter an optional key for your local/OpenAI-compatible server.")
                }
                HStack(spacing: 7) {
                    Group {
                        if showKey { TextField(provider.keyPlaceholder, text: $apiKey) }
                        else { SecureField(provider.keyPlaceholder, text: $apiKey) }
                    }
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15 * appFontScale))
                    .accessibilityLabel("API key")
                    .focused($focusedField, equals: .key)
                    Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }
                        .buttonStyle(.borderless)
                        .help(showKey ? "Hide API key" : "Show API key")
                    Button("Paste") { pasteKey() }.controlSize(.small)
                    if !apiKey.isEmpty || storedKeyFingerprint != nil {
                        Button("Clear") { clearKey() }.controlSize(.small)
                    }
                }
                HStack(alignment: .center, spacing: 7) {
                    Image(systemName: statusIconName).foregroundStyle(statusColor)
                    Text(keyStatus)
                        .font(.system(size: 14 * appFontScale))
                        .foregroundStyle(Color.primary.opacity(0.76))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if showsTestButton {
                        Button { testConnection() } label: {
                            HStack(spacing: 5) {
                                if testing { ProgressView().controlSize(.small) } else { Image(systemName: "bolt.fill") }
                                Text(testing ? "Testing…" : testButtonTitle)
                            }
                        }
                        .controlSize(.regular)
                        .disabled(!canTest)
                        .help("Send a tiny request to verify the provider, model and token")
                    }
                }
                aiCaption("Keys are stored in the protected owner-only settings database settings.sqlite3 (mode 0600, tokens table). They never appear in project files, logs or prompts, and there are no separate key files in Application Support.")
                Divider().opacity(0.45)
                HStack(spacing: 8) {
                    Button { showingProviderKeys = true } label: {
                        Label("All providers & API keys…", systemImage: "key.horizontal")
                    }
                    .controlSize(.regular)
                    .help("Open the complete list of all providers with secure fields to enter or replace API keys")
                    Spacer()
                }
            }
        }
    }

    var codexCard: some View {
        aiCard("Codex / ChatGPT subscription", icon: "terminal.fill", tint: .green) {
            VStack(alignment: .leading, spacing: 9) {
                aiBody("Codex can work through your ChatGPT Plus/Pro subscription using the same OAuth setup as Agent Zero/a0lite (device-code sign-in and the Codex Responses API), or through the installed codex CLI. Choose Codex CLI (local) as Provider, pick a Codex model in the Model field / Browse list, and sign in here. Tokens are stored only in the protected SQLite tokens table (settings.sqlite3, 0600).")
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: codexOAuthStatus.connected ? "checkmark.circle.fill" : "person.crop.circle.badge.questionmark")
                        .foregroundStyle(codexOAuthStatus.connected ? Color.green : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(codexOAuthStatus.summary).appFont(.caption, weight: .semibold).foregroundStyle(.primary)
                        if codexOAuthStatus.connected {
                            Text("Codex models are loaded from the OpenAI Codex /models endpoint with Refresh Models and chosen in the Codex model picker (automatic when empty).")
                                .appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(CodexCLI.status().summary).appFont(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                }
                if codexOAuthStatus.connected && provider != .codex {
                    VStack(alignment: .leading, spacing: 5) {
                        Button("Use Codex CLI (local) as provider") {
                            providerBinding.wrappedValue = .codex
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        aiCaption("Codex is signed in. Switch the provider to Codex CLI (local) to pick a Codex model here — only Codex/OpenAI subscription models are shown, never another provider's model list.")
                    }
                }
                if codexOAuthStatus.connected && provider == .codex {
                    VStack(alignment: .leading, spacing: 5) {
                        aiLabel("Model to use with Codex")
                        HStack(spacing: 7) {
                            if models.isEmpty {
                                TextField("Automatic (newest available Codex model) or type a model ID", text: $model)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 15 * appFontScale, design: .monospaced))
                                    .accessibilityLabel("Codex model")
                                    .onSubmit { save() }
                            } else {
                                Picker("Codex model", selection: Binding(
                                    get: { models.contains(where: { $0.id == model }) ? model : "" },
                                    set: { newValue in
                                        model = newValue
                                        save()
                                    }
                                )) {
                                    Text("Automatic (newest available)").tag("")
                                    ForEach(models) { item in
                                        Text(item.id).tag(item.id)
                                    }
                                }
                                .labelsHidden()
                                .accessibilityLabel("Codex model")
                            }
                            Button(loadingModels || syncingModels ? "Loading…" : "Refresh Models") {
                                loadModels(settings: currentSettings, token: trimmedKey, current: model, forceRefresh: true)
                            }
                            .controlSize(.small)
                            .disabled(loadingModels || syncingModels)
                        }
                        aiCaption("This model is used by Codex CLI (local) for prompts using the current AI settings, and is saved with profiles when you press Save. Only models returned by the Codex /models endpoint for your ChatGPT subscription are listed.")
                        if let error = modelsError {
                            Text(error).appFont(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                HStack(spacing: 8) {
                    if codexOAuthStatus.connected {
                        Button("Refresh usage") { loadCodexUsage() }
                            .controlSize(.small)
                            .disabled(loadingCodexUsage)
                        Button("Sign out") {
                            CodexOAuth.disconnect()
                            codexUsage = nil
                            codexUsageError = nil
                            refreshCodexState()
                            NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
                        }
                        .controlSize(.small)
                    } else {
                        Button {
                            showCodexLoginSheet = true
                            startCodexLogin()
                        } label: {
                            Label("Sign in with ChatGPT", systemImage: "person.badge.key")
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                    }
                    if loadingCodexUsage { ProgressView().controlSize(.small) }
                    Spacer(minLength: 4)
                }
                if let usage = codexUsage {
                    VStack(alignment: .leading, spacing: 8) {
                        codexUsageRow(usage.sessionWindow, fallbackTitle: "Session (5h)")
                        codexUsageRow(usage.weeklyWindow, fallbackTitle: "Weekly")
                        Text("Codex usage limits — 5-hour session window and weekly window. Updated \(usage.fetchedAt.formatted(date: .omitted, time: .shortened)).")
                            .appFont(.caption2).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else if let error = codexUsageError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                } else if codexOAuthStatus.connected {
                    Text("Press Refresh usage to load the 5-hour and weekly Codex usage progress.")
                        .appFont(.caption2).foregroundStyle(.secondary)
                }
                if let error = codexLoginError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                aiCaption("OAuth endpoints: auth.openai.com device-code flow, chatgpt.com/backend-api/codex Responses API and /usage. Same client id and flow as Agent Zero's Codex OAuth adapter.")
            }
        }
        .onAppear {
            refreshCodexWhenOpeningAISettings()
            compatibleProviders = OpenAICompatibleProviderStore.load()
            if codexOAuthStatus.connected && provider == .codex && models.isEmpty {
                loadModels(settings: currentSettings, token: trimmedKey, current: model)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .aiProfilesChanged)) { _ in
            compatibleProviders = OpenAICompatibleProviderStore.load()
        }
        .sheet(isPresented: $showCodexLoginSheet, onDismiss: {
            codexLoginTask?.cancel()
            codexLoginTask = nil
            codexDeviceLogin = nil
        }) {
            codexLoginSheet
        }
    }

    func codexUsageRow(_ window: CodexUsageWindow?, fallbackTitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let window {
                HStack(spacing: 6) {
                    Text(window.title.isEmpty ? fallbackTitle : window.title)
                        .appFont(.caption, weight: .semibold)
                    if !window.label.isEmpty {
                        Text(window.label).appFont(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text("\(Int(window.usedPercent.rounded()))% used · \(Int(window.remainingPercent.rounded()))% left")
                        .appFont(.caption2).foregroundStyle(window.usedPercent >= 90 ? Color.red : (window.usedPercent >= 70 ? Color.orange : Color.secondary))
                    if !window.resetLabel.isEmpty {
                        Text("· \(window.resetLabel)").appFont(.caption2).foregroundStyle(.secondary)
                    }
                }
                ProgressView(value: window.usedPercent, total: 100)
                    .tint(window.usedPercent >= 90 ? Color.red : (window.usedPercent >= 70 ? Color.orange : Color.green))
                    .frame(maxWidth: .infinity)
            } else {
                Text("\(fallbackTitle): no data in the usage response").appFont(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    var codexLoginSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "person.badge.key.fill").foregroundStyle(.tint)
                Text("Sign in with ChatGPT").appFont(.title3, weight: .bold)
            }
            if let login = codexDeviceLogin {
                Text("Open the sign-in page and enter this code:").appFont(.callout)
                Link(destination: login.verificationURL) {
                    Label(login.verificationURL.absoluteString, systemImage: "arrow.up.right.square")
                }
                .appFont(.callout)
                Text(login.userCode)
                    .font(.system(size: 28, weight: .bold, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Button("Copy code") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(login.userCode, forType: .string)
                }
                .controlSize(.small)
                Text(codexLoginStatus.isEmpty ? "Waiting for you to authorize in the browser…" : codexLoginStatus)
                    .appFont(.caption).foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(codexLoginStatus.isEmpty ? "Requesting a device code from auth.openai.com…" : codexLoginStatus)
                        .appFont(.callout)
                }
            }
            if let error = codexLoginError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    codexLoginTask?.cancel()
                    showCodexLoginSheet = false
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    func refreshCodexState() {
        codexOAuthStatus = CodexOAuth.status()
        codexUsage = CodexUsage.cached()
    }

    func startCodexLogin() {
        codexLoginError = nil
        codexDeviceLogin = nil
        codexLoginStatus = "Requesting a device code from auth.openai.com…"
        codexLoginTask?.cancel()
        codexLoginTask = Task {
            do {
                let login = try await CodexOAuth.startDeviceLogin()
                guard !Task.isCancelled else { return }
                codexDeviceLogin = login
                codexLoginStatus = "Waiting for you to authorize in the browser…"
                while !Task.isCancelled && Date() < login.expiresAt {
                    try? await Task.sleep(nanoseconds: UInt64(max(2, login.interval) * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    let poll = try await CodexOAuth.pollDeviceLogin(login)
                    if case .completed = poll {
                        codexDeviceLogin = nil
                        codexLoginStatus = ""
                        refreshCodexState()
                        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
                        status = SettingsStatus(message: "Signed in with ChatGPT for Codex OAuth.", isError: false)
                        if provider == .codex {
                            loadModels(settings: currentSettings, token: trimmedKey, current: model, forceRefresh: true)
                        }
                        loadCodexUsage()
                        showCodexLoginSheet = false
                        return
                    }
                }
                if !Task.isCancelled {
                    codexLoginError = "The sign-in code expired. Close and try again."
                    codexDeviceLogin = nil
                }
            } catch {
                if !Task.isCancelled {
                    codexLoginError = error.localizedDescription
                    codexDeviceLogin = nil
                }
            }
        }
    }

    /// Called whenever AI Settings is opened or the AI tab is shown: refresh
    /// Codex sign-in state and live-fetch the 5-hour/weekly usage windows.
    func refreshCodexWhenOpeningAISettings() {
        codexOAuthStatus = CodexOAuth.status()
        if let cached = CodexUsage.cached() { codexUsage = cached }
        if codexOAuthStatus.connected {
            loadCodexUsage()
        } else {
            codexUsageError = nil
            loadingCodexUsage = false
        }
    }

    /// Chooses LM Studio or Ollama: fills in the standard endpoint, saves the
    /// provider into the compatible-providers list so it can be chosen again,
    /// and starts the local server check + model list load.
    func chooseCompatiblePreset(_ preset: CompatibleProviderPreset) {
        provider = .custom
        baseURL = preset.standardBaseURL
        modelSelectionNote = nil
        let saved = OpenAICompatibleProviderStore.saveEndpoint(baseURL: preset.standardBaseURL, model: model)
        compatibleProviders = OpenAICompatibleProviderStore.load()
        status = SettingsStatus(
            message: "\(preset.rawValue) chosen — Base URL set to its standard endpoint \(preset.standardBaseURL). Press Refresh Models to list its models, then Save."
                + (saved == nil ? "" : " Saved into the compatible-providers list for next time."),
            isError: false
        )
        loadModels(settings: currentSettings, token: trimmedKey, current: model)
    }

    /// Chooses an already-saved compatible provider: fills in Base URL, its
    /// default model and its saved API key.
    func chooseSavedCompatibleProvider(_ saved: OpenAICompatibleProvider) {
        provider = .custom
        baseURL = saved.normalizedBaseURL
        modelSelectionNote = nil
        if !saved.trimmedModel.isEmpty { model = saved.trimmedModel }
        let key = AITokenStore.token(provider: .custom, baseURL: saved.normalizedBaseURL)
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        status = SettingsStatus(
            message: "\(saved.displayName) chosen — Base URL \(saved.normalizedBaseURL)"
                + (saved.trimmedModel.isEmpty ? "" : " · model \(saved.trimmedModel)")
                + ". Press Refresh Models or Save.",
            isError: false
        )
        loadModels(settings: currentSettings, token: trimmedKey, current: model)
    }

    /// Activates a saved OpenAI-compatible endpoint as the current provider,
    /// saves it as a profile, and refreshes the AI Settings model list.
    func useOpenAICompatibleProvider(_ custom: OpenAICompatibleProvider) {
        let modelName = custom.trimmedModel
        guard !modelName.isEmpty else {
            status = SettingsStatus(message: "Choose a model for \(custom.displayName) first, then press Use with AI.", isError: true)
            return
        }
        provider = .custom
        baseURL = custom.normalizedBaseURL
        model = modelName
        let key = AITokenStore.token(provider: .custom, baseURL: custom.normalizedBaseURL)
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        showKey = false
        status = nil
        loadModels(settings: AISettings(provider: .custom, baseURL: custom.normalizedBaseURL, model: modelName), token: key, current: modelName)
        save()
    }

    func loadCodexUsage() {
        guard !loadingCodexUsage else { return }
        loadingCodexUsage = true
        codexUsageError = nil
        Task {
            do {
                let usage = try await CodexOAuth.fetchUsage()
                codexUsage = usage
                codexOAuthStatus = CodexOAuth.status()
            } catch {
                codexUsageError = error.localizedDescription
            }
            loadingCodexUsage = false
        }
    }

    var aiProfilesCard: some View {
        aiCard("Saved provider & model choices", icon: "list.bullet.rectangle", tint: .purple) {
            VStack(alignment: .leading, spacing: 10) {
                aiBody("Every provider/model you save above is stored here. At each prompt you pick one of these choices — the app sends that prompt to exactly that provider and model. Use Remove to delete a choice; switching the picker at a prompt never changes your saved list.")
                if profiles.isEmpty {
                    aiCaption("No saved choices yet. Fill in a provider and model above and press Save.")
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(profiles.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }) { profile in
                            HStack(alignment: .center, spacing: 8) {
                                Image(systemName: profile.hasKey ? "checkmark.circle.fill" : "exclamationmark.circle")
                                    .foregroundStyle(profile.hasKey ? Color.green : Color.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(profile.displayName)
                                            .font(.system(size: 15 * appFontScale, weight: .semibold))
                                        if profile.isLocalhostBaseURL {
                                            Text("localhost")
                                                .font(.system(size: 9.5 * appFontScale, weight: .bold))
                                                .padding(.horizontal, 5).padding(.vertical, 2)
                                                .background(Color.blue.opacity(0.14), in: Capsule())
                                                .foregroundStyle(Color.blue)
                                                .help("This model runs on this Mac (local endpoint \(profile.normalizedBaseURL))")
                                        }
                                        if profile.isFreeTierModel {
                                            Text("FREE")
                                                .font(.system(size: 9.5 * appFontScale, weight: .bold))
                                                .padding(.horizontal, 5).padding(.vertical, 2)
                                                .background(Color.green.opacity(0.14), in: Capsule())
                                                .foregroundStyle(Color.green)
                                        }
                                    }
                                    Text("\(profile.baseURLDisplay) · \(profile.keySource)")
                                        .font(.system(size: 13 * appFontScale))
                                        .foregroundStyle(profile.isFreeTierWithoutToken ? Color.orange : Color.secondary)
                                }
                                Spacer(minLength: 8)
                                Button("Edit") { useProfile(profile) }
                                    .controlSize(.small)
                                    .help("Load this provider and model into the editor above")
                                Button("Remove") {
                                    profiles = AIProfileStore.remove(id: profile.id)
                                    NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
                                    status = SettingsStatus(message: "Removed \(profile.displayName) from the saved choices.", isError: false)
                                }
                                .controlSize(.small)
                                .help("Remove this provider/model from the per-prompt choices")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                aiCaption("Profiles are saved in the settings SQLite database as provider + endpoint + model only. API keys stay in the protected tokens table of the same database.")
            }
        }
        .animation(.easeInOut(duration: 0.18), value: profiles)
    }

    var aiModelStatusRow: some View {
        HStack(alignment: .top, spacing: 8) {
            if loadingModels || syncingModels {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: modelStatusIcon)
                    .foregroundStyle(modelStatusIconColor)
                    .font(.system(size: 13 * appFontScale, weight: .semibold))
                    .frame(width: 16, height: 16)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(modelStatusText)
                    .font(.system(size: 14.5 * appFontScale))
                    .foregroundStyle(modelsError != nil ? Color.orange : Color.primary.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
                if pickerEndpointIsLocalhost {
                    HStack(alignment: .center, spacing: 6) {
                        if localServerRunning == nil || localServerBusy {
                            ProgressView().controlSize(.mini)
                        } else if localServerRunning == true {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .font(.system(size: 12 * appFontScale, weight: .semibold))
                        } else {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.system(size: 12 * appFontScale, weight: .semibold))
                        }
                        Text(localServerStatusText)
                            .font(.system(size: 14 * appFontScale))
                            .foregroundStyle(localServerRunning == false ? Color.orange : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if let commands = localServerCommands, !localServerBusy {
                            if localServerRunning == false {
                                Button("Start \(commands.label)") { startLocalServer() }
                                    .buttonStyle(.borderedProminent)
                                    .tint(appAccent)
                                    .controlSize(.small)
                                    .help("Start the \(commands.label) server on this Mac and wait until it is ready — prompts and Refresh Models start it automatically too")
                            } else if localServerRunning == true {
                                Button("Stop \(commands.label)") { stopLocalServer() }
                                    .controlSize(.small)
                                    .help("Stop the \(commands.label) server to free its memory when local models are not needed")
                            }
                        }
                    }
                    Text(localModelMemoryAdviceText)
                        .font(.system(size: 13.5 * appFontScale))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .help("Recommended model size and context for this Mac's memory")
                }
                if !models.isEmpty, !trimmedModelInput.isEmpty, !models.contains(where: { $0.id == trimmedModelInput }) {
                    Text("Not in the loaded list — you can still save this model ID or press Refresh Models.")
                        .font(.system(size: 14 * appFontScale))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let note = modelSelectionNote {
                    Text(note)
                        .font(.system(size: 14 * appFontScale))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if provider != .codex {
                Button { loadModels(settings: currentSettings, token: trimmedKey, current: model, forceRefresh: true) } label: {
                    Label(loadingModels ? "Loading…" : (syncingModels ? "Syncing…" : "Refresh Models"), systemImage: "arrow.clockwise")
                }
                .controlSize(.regular)
                .disabled(loadingModels || syncingModels || testing)
                .help("Fetch this provider's live model list and update the cache")
            }
        }
        .task(id: localServerProbeKey) {
            await probeLocalServer()
        }
    }

    var localServerStatusText: String {
        let endpoint = localServerProbeKey
        if localServerBusy {
            return localServerRunning == true
                ? "Stopping the local server at \(endpoint)…"
                : "Starting the local server at \(endpoint)…"
        }
        if localServerRunning == nil {
            return "Checking the local server at \(endpoint)…"
        }
        if localServerRunning == true {
            return "Local server running at \(endpoint) — ready to use."
        }
        return "Local server not running at \(endpoint) — start Ollama or LM Studio (or your local model server) first, then press Refresh Models."
    }

    /// Start/stop commands for the selected local endpoint, when it is a known
    /// server (LM Studio on 1234, Ollama on 11434).
    var localServerCommands: LocalModelServer.ServerCommands? {
        LocalModelServer.commands(forBaseURL: localServerProbeKey)
    }

    /// Starts the selected local server (LM Studio / Ollama) and waits until
    /// it answers, so it can be used immediately.
    func startLocalServer() {
        guard let commands = localServerCommands, !localServerBusy else { return }
        localServerBusy = true
        let endpoint = localServerProbeKey
        Task {
            let running = await LocalModelServer.ensureRunning(baseURL: endpoint)
            await MainActor.run {
                localServerBusy = false
                localServerRunning = running
                status = SettingsStatus(
                    message: running
                        ? "\(commands.label) server started at \(endpoint) — ready to use."
                        : "Could not start the \(commands.label) server at \(endpoint). Start it manually (LM Studio: `lms server start`; Ollama: open the Ollama app or run `ollama serve`), then press Refresh Models.",
                    isError: !running
                )
            }
        }
    }

    /// Stops the selected local server to free its memory when local models
    /// are not needed.
    func stopLocalServer() {
        guard let commands = localServerCommands, !localServerBusy else { return }
        localServerBusy = true
        let endpoint = localServerProbeKey
        Task {
            let stopSucceeded = await LocalModelServer.stop(baseURL: endpoint)
            let running = await LocalModelServer.isRunning(baseURL: endpoint)
            await MainActor.run {
                localServerBusy = false
                localServerRunning = running
                status = SettingsStatus(
                    message: stopSucceeded && !running
                        ? "\(commands.label) server stopped — its memory is free again. Start it again any time with the Start button or by sending a prompt."
                        : (running
                            ? "\(commands.label) server is still running at \(endpoint)."
                            : "\(commands.label) server appears stopped at \(endpoint)."),
                    isError: false
                )
            }
        }
    }

    /// Correct local-server settings for THIS Mac's memory: model size and
    /// context that fit, next to macOS and Xcode keeping their share.
    var localModelMemoryAdviceText: String {
        let advice = LocalModelServer.memoryAdvice()
        let context = advice.recommendedContext >= 1024 ? "\(advice.recommendedContext / 1024)k" : "\(advice.recommendedContext)"
        return "This Mac has \(advice.totalGB) GB memory — comfortable with quantized (q4) models up to \(advice.comfortableModelB)B; \(advice.tightModelB)B fits when the Mac is otherwise idle. Set the context to \(context) or less (Ollama: num_ctx; LM Studio: context length), run one request at a time (OLLAMA_NUM_PARALLEL=1), and close large apps such as Xcode while the model works."
    }

    var modelPlaceholder: String {
        if loadingModels && models.isEmpty { return "Loading models…" }
        if provider == .codex { return "Codex model ID (optional — automatic when empty for ChatGPT sign-in)" }
        return provider == .custom ? "Model ID (e.g. llama3.2)" : "Choose or type a model ID"
    }

    var modelStatusIcon: String {
        if modelsError != nil { return "exclamationmark.triangle.fill" }
        if models.isEmpty { return "info.circle" }
        return "checkmark.circle.fill"
    }

    var modelStatusIconColor: Color {
        if modelsError != nil { return .orange }
        if models.isEmpty { return .secondary }
        return .green
    }

    var modelStatusText: String {
        if provider == .codex && !CodexOAuth.isConnected() {
            return "Codex CLI (local) runs the installed codex CLI with its own model. Leave the model empty for the Codex default, or type a Codex model ID. Sign in with ChatGPT below to load your subscription models."
        }
        if provider == .codex && CodexOAuth.isConnected() && models.isEmpty {
            return "Signed in with ChatGPT — press Refresh Models to load your OpenAI Codex subscription models, or type a model ID (automatic when empty)."
        }
        if loadingModels { return "Loading models from \(provider.rawValue)…" }
        if syncingModels { return "Syncing models from \(provider.rawValue)… showing cached list." }
        if let modelsError {
            return modelsError.lowercased().hasPrefix("could not load models") ? modelsError : "Could not load models: \(modelsError)"
        }
        if models.isEmpty {
            if provider.requiresKey && trimmedKey.isEmpty {
                return "Enter an API key and press Refresh Models to load and cache the provider's model list."
            }
            return "No cached models for \(provider.rawValue) yet — press Refresh Models to sync and cache them (or type a model ID)."
        }
        let freeCount = models.filter { $0.isFree == true }.count
        let freeNote = freeCount > 0 ? " · \(freeCount) free" : ""
        let cacheNote = modelCacheDate.map { " · cached \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        return "Loaded \(models.count) \(provider == .custom ? "models" : "coding/chat models") from \(provider.rawValue)\(freeNote)\(cacheNote)."
    }

    var visibleModels: [ProviderModel] {
        var result = models
        if let category = modelCategoryFilter {
            result = result.filter { $0.category == category }
        }
        if showFreeOnlyModels {
            result = result.filter { $0.isFree == true }
        }
        return result
    }

    var filteredModels: [ProviderModel] {
        let query = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = query.isEmpty ? visibleModels : visibleModels.filter { $0.searchText.contains(query) }
        return base.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    var modelPickerPopover: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Models from \(provider.rawValue)\(pickerEndpointIsLocalhost ? " · localhost" : "")")
                .font(.system(size: 15 * appFontScale, weight: .bold))
            Text("\(models.count) loaded · \(models.filter { $0.isFree == true }.count) free · \(visibleModels.count) shown")
                .font(.system(size: 13 * appFontScale))
                .foregroundStyle(.secondary)
            TextField("Search models…", text: $modelSearch)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15 * appFontScale))
            HStack(spacing: 8) {
                Picker("Type", selection: $modelCategoryFilter) {
                    Text("All types").tag(ModelCategory?.none)
                    ForEach(ModelCategory.allCases, id: \.self) { category in
                        Text(category.rawValue).tag(ModelCategory?.some(category))
                    }
                }
                .labelsHidden()
                .frame(width: 130)
                Toggle("Free only", isOn: $showFreeOnlyModels)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 13 * appFontScale))
                Spacer()
            }
            if filteredModels.isEmpty {
                Text(visibleModels.isEmpty ? "No models match this filter." : "No models match your search.")
                    .font(.system(size: 14 * appFontScale))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filteredModels) { item in
                            modelPickerRow(item)
                        }
                    }
                    .padding(.trailing, 4)
                }
                .frame(maxHeight: 330)
            }
        }
        .padding(12)
        .frame(width: 470)
        .background(appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0))
    }

    func modelPickerRow(_ item: ProviderModel) -> some View {
        let selected = item.id == trimmedModelInput
        let name = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Button { chooseModel(item.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? appAccent : Color.secondary)
                    .font(.system(size: 13 * appFontScale))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.id)
                        .font(.system(size: 15 * appFontScale, weight: .medium, design: .monospaced))
                        .foregroundStyle(selected ? appAccent : Color.primary)
                        .multilineTextAlignment(.leading)
                    if !name.isEmpty, name.caseInsensitiveCompare(item.id) != .orderedSame {
                        Text(name)
                            .font(.system(size: 14 * appFontScale))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if pickerEndpointIsLocalhost {
                    Text("localhost")
                        .font(.system(size: 9.5 * appFontScale, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.blue)
                        .help("This model runs on this Mac (local endpoint)")
                }
                if let isFree = item.isFree {
                    Text(isFree ? "FREE" : "PAID")
                        .font(.system(size: 9.5 * appFontScale, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background((isFree ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                        .foregroundStyle(isFree ? Color.green : Color.orange)
                }
                modelCategoryBadge(item.category)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? appAccent.opacity(0.14) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    func chooseModel(_ id: String) {
        model = id
        showingModelPicker = false
        modelSelectionNote = nil
        if let item = models.first(where: { $0.id == id }), item.isFree == true {
            alertIfFreeTierHasNoToken(provider: provider)
        }
        // Selecting a local (Ollama/LM Studio) model re-checks that the server
        // is actually running right now.
        if pickerEndpointIsLocalhost {
            Task { await probeLocalServer() }
        }
        status = SettingsStatus(message: "Model selected: \(id). Press Save to keep this provider & model choice.", isError: false)
    }

    /// When selecting a free-tier model, verify an API token is still available
    /// for its provider; alert when none is stored or entered.
    func alertIfFreeTierHasNoToken(provider kind: AIProviderKind) {
        guard kind.requiresKey else { return }
        let hasEntered = !trimmedKey.isEmpty
        let hasStored = AITokenStore.hasToken(account: kind.rawValue)
        guard !hasEntered && !hasStored else { return }
        freeTokenAlertProvider = kind
        showFreeTokenAlert = true
    }

    func modelCategoryBadge(_ category: ModelCategory) -> some View {
        Label(category.rawValue, systemImage: category.symbolName)
            .font(.system(size: 10.5 * appFontScale, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }

    func useProfile(_ profile: AIProfile) {
        provider = profile.provider
        baseURL = profile.baseURL
        model = profile.model
        let key = AITokenStore.token(provider: profile.provider, baseURL: profile.baseURL)
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        if profile.isFreeTierWithoutToken {
            freeTokenAlertProvider = profile.provider
            showFreeTokenAlert = true
        }
        status = SettingsStatus(message: "Loaded \(profile.displayName) into the editor. Press Save to update this choice.", isError: false)
        loadModels(settings: profile.settings, token: key, current: profile.model)
    }

    func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).appFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    func panel<Content: View>(_ title: String, icon: String, defaultExpanded: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        SettingsFoldPanel(
            foldID: "settings.\(SettingsFold.slug(title))",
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
}
