import SwiftUI
import AppKit

extension Notification.Name {
    static let settingsTabRequested = Notification.Name("io.jphsystems.IOSBuildAssistant.settingsTabRequested")
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case app = "App"
    case ai = "AI"
    case mcp = "MCP"
    case terminal = "Terminal"
    case skills = "Skills"
    case externalAgents = "External Agents"
    case automation = "Automation"
    case build = "Build"
    case frameworks = "Frameworks"
    case tools = "Tools"
    case publish = "Publish"
    case sync = "Backup"

    var id: String { rawValue }
}

@MainActor struct SettingsView: View {
    @Environment(\.colorScheme) var appearance
    @Environment(\.appTheme) var appTheme
    @Environment(\.appAccent) var appAccent
    @Environment(\.appFontScale) var appFontScale
    @Environment(\.appExperienceMode) var experienceMode
    @ObservedObject var filterState = SettingsFilterState.shared
    @State var reduceMotion = AppMotion.isReduced
    @ObservedObject var experience = AppExperienceModel.shared
    @ObservedObject var preferences = AppPreferencesModel.shared
    @ObservedObject var themeModel = AppThemeModel.shared
    @FocusState var focusedField: Field?
    @State var codexOAuthStatus = CodexOAuth.status()
    @State var codexUsage: CodexUsage? = CodexUsage.cached()
    @State var codexUsageError: String?
    @State var loadingCodexUsage = false
    @State var codexDeviceLogin: CodexDeviceLogin?
    @State var codexLoginStatus = ""
    @State var codexLoginError: String?
    @State var showCodexLoginSheet = false
    @State var codexLoginTask: Task<Void, Never>?
    @State var selectedTab: SettingsTab
    @State var modelsLoadedOnce = false
    @State var provider: AIProviderKind = .openAI
    @State var baseURL = AIProviderKind.openAI.defaultBaseURL
    @State var model = ""
    @State var apiKey = ""
    @State var loadedKey = ""
    @State var storedKeyFingerprint: String?
    @State var showKey = false
    @State var loaded = false
    @State var testing = false
    @State var status: SettingsStatus?
    @State var appearanceMode = AppearanceStore.load()
    @State var models: [ProviderModel] = []
    @State var loadingModels = false
    @State var modelsError: String?
    /// nil = not checked yet, true/false = local model server (Ollama/LM Studio)
    /// reachable or not, for the localhost endpoint currently selected above.
    @State var localServerRunning: Bool? = nil
    /// Saved OpenAI-compatible providers (LM Studio, Ollama, vLLM, gateways —
    /// more can be added) so they can be chosen again from the provider card.
    @State var compatibleProviders: [OpenAICompatibleProvider] = []
    /// True while a Start/Stop local server command is running.
    @State var localServerBusy = false
    @State var modelSelectionNote: String?
    @State var showingModelPicker = false
    @State var modelSearch = ""
    @State var modelLoadID = UUID()
    @State var showingProviderKeys = false
    @State var showFreeOnlyModels = false
    @State var profiles: [AIProfile] = []
    @State var modelCategoryFilter: ModelCategory? = nil
    @State var syncingModels = false
    @State var modelCacheDate: Date?
    @State var showSavedAlert = false
    @State var savedAlertTitle = "Provider & key saved"
    @State var savedAlertMessage = ""
    @State var showFreeTokenAlert = false
    @State var freeTokenAlertProvider: AIProviderKind = .openAI
    @State var agentMemoryNotes = ""
    @State var agentMemoryRuns: [AgentMemoryEntry] = []
    @State var developerName = DeveloperIdentityStore().loadName()
    @State var developerLogoPNG: Data? = DeveloperIdentityStore().loadLogoPNG()
    @State var includeDeveloperIdentityInAbout = DeveloperIdentityStore().loadIncludeInAbout()
    @State var organizationIdentifier = AppIdentityStore.loadOrganizationIdentifier()
    @State var showMoreOptions = false
    @State var confirmCleanProjectData = false

    init(initialTab: SettingsTab = .app) {
        _selectedTab = State(initialValue: initialTab)
    }

    enum Field: Hashable {
        case baseURL, model, key
    }

    struct SettingsStatus {
        let message: String
        let isError: Bool
    }

    var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    var experiencePolicy: AppExperiencePolicy { AppExperiencePolicy(experienceMode) }

    var currentSettings: AISettings {
        AISettings(provider: provider, baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines), model: model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            tabBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    settingsFilterBar
                    if selectedTab == .app { appSettingsGuide }
                    if selectedTab == .ai { aiSettingsGuide }
                    if selectedTab == .app {
                        experienceSetupPanel
                        appearancePanel
                        themePanel
                        developerPanel
                        appIdentityPanel
                        behaviorPanel
                        if experiencePolicy.showsSettingsMoreOptions {
                            moreOptionsPanel
                        } else {
                            easyTextSizePanel
                        }
                    } else if selectedTab == .ai {
                        aiProviderCard
                        if experiencePolicy.showsAIFallbackAndProfiles {
                            OpenAICompatibleProvidersView { custom in
                                useOpenAICompatibleProvider(custom)
                            }
                            AIFallbackChainView()
                            codexCard
                            aiProfilesCard
                        } else {
                            easyAIAdvancedNote
                        }
                    } else if selectedTab == .mcp {
                        MCPSettingsView()
                    } else if selectedTab == .terminal {
                        AgentTerminalSettingsView()
                    } else if selectedTab == .skills {
                        SkillsSettingsView()
                    } else if selectedTab == .externalAgents {
                        ExternalAgentsSettingsView()
                    } else if selectedTab == .automation {
                        AutomationSettingsView()
                    } else if selectedTab == .build {
                        BuildSettingsView()
                    } else if selectedTab == .frameworks {
                        FrameworksSettingsView()
                    } else if selectedTab == .tools {
                        WorkspaceToolsSettingsView()
                    } else if selectedTab == .publish {
                        PublishSettingsView()
                    } else if selectedTab == .sync {
                        BackupSyncSettingsView()
                    }
                }
                .padding(18)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .alert(savedAlertTitle, isPresented: $showSavedAlert) {
                Button("OK") {}
            } message: {
                Text(savedAlertMessage)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvas)
        .alert("Clean project data?", isPresented: $confirmCleanProjectData) {
            Button("Cancel", role: .cancel) {}
            Button("Clean Project Data", role: .destructive) {
                ProjectDataCleaner.cleanProjectData { line in
                    status = SettingsStatus(message: line, isError: false)
                }
                status = SettingsStatus(message: "Project data cleaned — autosave, saved app icons and AI edit backups cleared. App, AI and developer settings were kept.", isError: false)
            }
        } message: {
            Text("Clears the New Project autosave, saved app icons and AI edit/fix backups so you can start completely fresh. App Settings, AI providers/models/profiles, tokens, developer identity, Skills and MCP settings are kept.")
        }
        .sheet(isPresented: $showingProviderKeys) {
            ProviderKeysView()
        }
        .task { load() }
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabRequested)) { notification in
            if let raw = notification.object as? String, let tab = SettingsTab(rawValue: raw) {
                selectedTab = experiencePolicy.showsSettingsTab(tab) ? tab : .app
                if tab == .ai && loaded { refreshCodexWhenOpeningAISettings() }
            }
        }
        .onChange(of: experienceMode) { _, _ in
            if !experiencePolicy.showsSettingsTab(selectedTab) {
                selectedTab = .app
                status = SettingsStatus(message: "Setup mode changed — advanced tabs are hidden in Easy mode. Switch to Advanced to configure them.", isError: false)
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            status = nil
            guard newTab == .ai, loaded else { return }
            refreshCodexWhenOpeningAISettings()
            guard !modelsLoadedOnce, !loadingModels else { return }
            loadModels(settings: currentSettings, token: trimmedKey, current: model)
        }
    }

    var settingsFilterBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .foregroundStyle(.secondary)
            TextField("Filter cards on this page…", text: $filterState.query)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5 * appFontScale))
                .frame(maxWidth: 280)
            if !filterState.query.isEmpty {
                Button("Clear") { filterState.query = "" }
                    .controlSize(.small)
            }
            Spacer(minLength: 6)
            Button("Expand All") {
                NotificationCenter.default.post(name: .settingsFoldAll, object: true)
            }
            .controlSize(.small)
            .help("Expand every settings card on this page (state is remembered)")
            Button("Collapse All") {
                NotificationCenter.default.post(name: .settingsFoldAll, object: false)
            }
            .controlSize(.small)
            .help("Collapse every settings card on this page (state is remembered)")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 143/255.0, green: 104/255.0, blue: 240/255.0), Color(red: 67/255.0, green: 126/255.0, blue: 235/255.0)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "sparkles")
                    .font(.system(size: 22 * appFontScale, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(settingsTitle).appFont(.title2, weight: .bold).foregroundStyle(appAccent)
                Text(settingsSubtitle)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Label("\(experience.mode.shortTitle) mode", systemImage: experience.mode.icon)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(experience.mode == .easy ? Color.green : appAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background((experience.mode == .easy ? Color.green : appAccent).opacity(0.12), in: Capsule())
                .overlay(Capsule().strokeBorder((experience.mode == .easy ? Color.green : appAccent).opacity(0.28)))
                .help("Current setup mode — change it in App → Setup mode")
            Label(settingsBadgeTitle, systemImage: settingsBadgeIcon)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(appAccent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(appAccent.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    var settingsTitle: String {
        switch selectedTab {
        case .app: return "App Settings"
        case .ai: return "AI Settings"
        case .mcp: return "MCP Servers"
        case .terminal: return "Agent Terminal"
        case .skills: return "Agent Skills"
        case .externalAgents: return "External Agents"
        case .automation: return "Automation"
        case .build: return "Build"
        case .frameworks: return "Frameworks"
        case .tools: return "Tools"
        case .publish: return "App Store Publishing"
        case .sync: return "Backup & Sync"
        }
    }

    var settingsSubtitle: String {
        switch selectedTab {
        case .app: return "Application appearance, developer identity and preferences."
        case .ai: return "Fill in any provider and model, save the choice, and pick it for each prompt. No automatic routing."
        case .mcp: return "Model Context Protocol servers (Context7, DeepWiki and read-only GitHub) that supply current docs and code context to the coding agent."
        case .terminal: return "Optional Phase 3 persistent terminal tool for the coding agent — off by default, explicit folder trust and command approvals."
        case .skills: return "Reusable SKILL.md instructions injected into the coding agent during Create with AI."
        case .externalAgents: return "Local CLI/ACP agents and HTTP endpoints you can select per prompt alongside provider/model profiles."
        case .automation: return "Plan approval, project instructions, hooks, custom slash commands and token/usage tracking."
        case .build: return "Advanced-only build tweaks: clean builds, quiet output, parallel jobs and .xcresult bundles."
        case .frameworks: return "Advanced-only built-in framework plugins (Vanilla WebView, Capacitor 9, Tauri v2 and Godot 4) with per-app native device plugins and requirement checks."
        case .tools: return "Doctor diagnostics, preset bundles, MCP prompts, shared slash commands and safe unused Swift cleanup."
        case .publish: return "App Store Connect API key for TestFlight and App Store uploads, stored only in the protected SQLite tokens table."
        case .sync: return "Export or import your complete setup, or sync a passphrase-encrypted backup through iCloud Drive to another Mac."
        }
    }

    var settingsBadgeTitle: String {
        switch selectedTab {
        case .app: return "App"
        case .ai: return "BYOK"
        case .mcp: return "MCP"
        case .terminal: return "Terminal"
        case .skills: return "Skills"
        case .externalAgents: return "Agents"
        case .automation: return "Auto"
        case .build: return "Build"
        case .frameworks: return "Frameworks"
        case .tools: return "Tools"
        case .publish: return "Publish"
        case .sync: return "Backup"
        }
    }

    var settingsBadgeIcon: String {
        switch selectedTab {
        case .app: return "gearshape.fill"
        case .ai: return "key.fill"
        case .mcp: return "puzzlepiece.extension.fill"
        case .terminal: return "terminal.fill"
        case .skills: return "book.closed.fill"
        case .externalAgents: return "terminal.fill"
        case .automation: return "gearshape.2.fill"
        case .build: return "hammer.circle.fill"
        case .frameworks: return "square.stack.3d.up.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        case .publish: return "paperplane.fill"
        case .sync: return "arrow.triangle.2.circlepath.icloud.fill"
        }
    }

    var tabHint: String {
        switch selectedTab {
        case .app: return "Applied immediately to every window."
        case .ai: return "Save stores this provider/model choice and key; each prompt can pick any saved choice."
        case .mcp: return "HTTP tokens stay in SQLite (mcp.<id>); local stdio commands run only during AI runs or Test and stop immediately."
        case .terminal: return "Off by default. Trusted folders and allowed commands live in SQLite; closing a run kills the shell process group."
        case .skills: return "SKILL.md files are saved immediately; toggles apply to the next generation."
        case .externalAgents: return "Profiles live in the external_agents table; tokens stay masked under agent.<id>."
        case .automation: return "Saved in settings.sqlite3: plan approval, instruction files, hooks, slash commands and usage."
        case .build: return "Applied as safe xcodebuild arguments on the next build; Easy mode ignores these tweaks."
        case .frameworks: return "Advanced only · all plugins off by default · requirements are checked when chosen, opened, built and in Doctor."
        case .tools: return "Doctor, presets, MCP prompts and source cleanup — actions run only when you press a button."
        case .publish: return "App Store Connect API credentials live in the protected tokens table and power TestFlight uploads."
        case .sync: return "One backup moves settings, projects, skills, MCP/agents and identity; tokens are optional and passphrase-encrypted."
        }
    }

    var tabBar: some View {
        HStack(spacing: 12) {
            Picker("Setup", selection: $selectedTab) {
                ForEach(experiencePolicy.visibleSettingsTabs) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .tint(appTheme.accentColor)
            .labelsHidden()
            .frame(width: experiencePolicy.isAdvanced ? 1010 : 430)
            .accessibilityLabel("Settings area")
            Spacer(minLength: 8)
            Text(tabHint)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 10)
    }

    var footer: some View {
        HStack(spacing: 12) {
            footerStatus
            Spacer(minLength: 12)
            Button { AppWindows.showStartScreen() } label: {
                Label("Start", systemImage: "house")
            }
            .controlSize(.small)
            .fixedSize(horizontal: true, vertical: false)
            .help("Close Settings and return to the Start Here screen")
            Button("Close") { AppWindows.closeWindow("settings") }
                .keyboardShortcut(.cancelAction)
            if selectedTab == .ai {
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .keyboardShortcut(.defaultAction)
                    .disabled(testing)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .alert("No tokens saved for \(freeTokenAlertProvider.rawValue)", isPresented: $showFreeTokenAlert) {
            if let url = freeTokenAlertProvider.apiKeyURL {
                Button("Open key page") { NSWorkspace.shared.open(url) }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("You selected a free-tier model, but no API token is saved for \(freeTokenAlertProvider.rawValue). Paste its key in the API key field and press Test Token / Save, or add it on All Providers & API Keys. The prompt will fail with a missing-key error until a token is saved.")
        }
    }

    var footerStatus: some View {
        HStack(spacing: 9) {
            if testing {
                ProgressView().controlSize(.small)
                Text("Testing \(provider.rawValue)…").appFont(.callout).foregroundStyle(.secondary)
            } else if let status {
                Image(systemName: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(status.isError ? Color.orange : Color.green)
                Text(status.message)
                    .appFont(.callout)
                    .lineLimit(2)
                    .help(status.message)
            } else {
                Image(systemName: selectedTab == .app || selectedTab == .terminal || selectedTab == .skills || selectedTab == .externalAgents || selectedTab == .automation || selectedTab == .build || selectedTab == .frameworks || selectedTab == .tools || selectedTab == .publish || selectedTab == .sync ? "checkmark.circle" : "lock.shield").foregroundStyle(.secondary)
                Text(footerHint).appFont(.callout).foregroundStyle(.secondary)
            }
        }
    }

    var footerHint: String {
        switch selectedTab {
        case .app: return "Changes apply immediately."
        case .skills: return "Skills are saved immediately and injected into Create with AI."
        case .ai: return "Save stores this provider/model choice and key; each prompt can pick any saved choice."
        case .mcp: return "HTTP tokens stay in SQLite; local stdio processes start on demand only."
        case .terminal: return "Agent terminal is off by default; folder trust and command approvals apply."
        case .externalAgents: return "Profiles are saved in settings.sqlite3; tokens are protected and masked."
        case .automation: return "Plan approval, hooks and slash commands apply to the next AI run."
        case .build: return "Advanced build options are saved locally and apply to the next build."
        case .frameworks: return "Framework plugins are Advanced-only. Enable WebView, Capacitor, Tauri v2 or Godot 4 here, then choose one in New Project."
        case .tools: return "Presets, diagnostics and source cleanup are saved locally; deleting a preset never deletes your commands or hooks."
        case .publish: return "App Store Connect key is stored in the protected SQLite tokens table."
        case .sync: return "Backup files and iCloud Drive snapshots are manual transfers — the live SQLite database is never synced directly."
        }
    }

    var keyStatus: String {
        if let fingerprint = storedKeyFingerprint {
            if trimmedKey == loadedKey { return "Stored in protected file · ends in \(fingerprint)" }
            if trimmedKey.isEmpty { return "Key cleared — press Save to remove it from the protected file." }
            return "New key entered — press Save to store it in the protected file."
        }
        if !trimmedKey.isEmpty { return "Key entered — press Save to store it in the protected file." }
        if !provider.requiresKey { return "No API key — fine for local endpoints." }
        return "No key stored for \(provider.rawValue)."
    }

    var statusIconName: String {
        if storedKeyFingerprint != nil, trimmedKey == loadedKey, !trimmedKey.isEmpty { return "checkmark.seal.fill" }
        if !trimmedKey.isEmpty { return "key.fill" }
        if !provider.requiresKey { return "checkmark.seal" }
        return "key"
    }

    var statusColor: Color {
        if storedKeyFingerprint != nil, trimmedKey == loadedKey, !trimmedKey.isEmpty { return .green }
        if !trimmedKey.isEmpty { return .accentColor }
        return .secondary
    }

    func load() {
        guard !loaded else { return }
        let settings = AISettingsStore.load()
        provider = settings.provider
        baseURL = settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.baseURL
        model = settings.model
        appearanceMode = AppearanceStore.load()
        developerName = DeveloperIdentityStore().loadName()
        developerLogoPNG = DeveloperIdentityStore().loadLogoPNG()
        includeDeveloperIdentityInAbout = DeveloperIdentityStore().loadIncludeInAbout()
        organizationIdentifier = AppIdentityStore.loadOrganizationIdentifier()
        let key = AITokenStore.token(provider: settings.provider, baseURL: settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.baseURL)
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        agentMemoryNotes = AgentMemoryStore.notes
        agentMemoryRuns = AgentMemoryStore().load()
        profiles = AIProfileStore.loadOrSeed(from: settings)
        loaded = true
        if selectedTab == .ai {
            // Cache-first: reading cached models is instant; Codex usage live-refreshes on open.
            refreshCodexWhenOpeningAISettings()
            loadModels(settings: settings, token: key, current: settings.model)
        }
    }

    func selectProvider(_ newProvider: AIProviderKind) {
        provider = newProvider
        baseURL = newProvider.defaultBaseURL
        model = ""
        showKey = false
        status = nil
        let key = AITokenStore.token(provider: newProvider, baseURL: newProvider.defaultBaseURL)
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        let settings = AISettings(provider: newProvider, baseURL: newProvider.defaultBaseURL, model: "")
        loadModels(settings: settings, token: key, current: "")
    }

    /// Applies model selection from a cached or freshly loaded list. No free-only
    /// or routing rules: every listed model can be chosen; free models are marked.
    func applyModelSelection(fetched: [ProviderModel], requestedProvider: AIProviderKind, desired: String) {
        guard !fetched.isEmpty else { return }
        let offered = fetched.contains(where: { $0.id == desired })
        if desired.isEmpty || requestedProvider == .custom && false {
            if let chosen = ModelCatalog.preferredModel(for: requestedProvider, from: fetched, current: desired) { model = chosen }
            return
        }
        if !desired.isEmpty, !offered {
            if let chosen = ModelCatalog.preferredModel(for: requestedProvider, from: fetched, current: desired) {
                model = chosen
                modelSelectionNote = "Saved model \(desired) is not offered by \(requestedProvider.rawValue); selected \(chosen)."
            }
        }
    }

    /// Reads the persistent model-list cache synchronously; only Refresh Models
    /// (forceRefresh) starts a live network fetch.
    func loadModels(settings override: AISettings? = nil, token overrideToken: String? = nil, current: String? = nil, forceRefresh: Bool = false) {
        let settings = override ?? currentSettings
        let requestedProvider = settings.provider
        if requestedProvider == .codex && !CodexOAuth.isConnected() {
            models = []
            modelsError = nil
            modelSelectionNote = nil
            modelCacheDate = nil
            loadingModels = false
            syncingModels = false
            modelsLoadedOnce = true
            showingModelPicker = false
            return
        }
        let key = (overrideToken ?? trimmedKey).trimmingCharacters(in: .whitespacesAndNewlines)
        let desired = (current ?? model).trimmingCharacters(in: .whitespacesAndNewlines)
        let requestID = UUID()
        modelLoadID = requestID
        modelsError = nil
        modelSelectionNote = nil
        showingModelPicker = false
        modelSearch = ""

        let cached = ModelCatalogCache.load(provider: requestedProvider, baseURL: settings.trimmedBaseURL)
        if let cached {
            models = cached.models
            modelCacheDate = cached.fetchedAt
            loadingModels = false
            syncingModels = false
            applyModelSelection(fetched: cached.models, requestedProvider: requestedProvider, desired: desired)
            modelsLoadedOnce = true
            if !forceRefresh { return }
        } else {
            models = []
            modelCacheDate = nil
            loadingModels = false
            syncingModels = false
            modelsLoadedOnce = true
            if !forceRefresh { return }
        }
        if requestedProvider.requiresKey && key.isEmpty {
            loadingModels = false
            syncingModels = false
            return
        }
        if cached != nil { syncingModels = true } else { loadingModels = true }
        Task {
            do {
                let fetched = try await ModelCatalog.fetchModels(settings: settings, token: key)
                guard modelLoadID == requestID else { return }
                models = fetched
                modelCacheDate = Date()
                loadingModels = false
                syncingModels = false
                if fetched.isEmpty {
                    modelsError = "\(requestedProvider.rawValue) returned no models."
                    return
                }
                applyModelSelection(fetched: fetched, requestedProvider: requestedProvider, desired: desired)
            } catch {
                guard modelLoadID == requestID else { return }
                loadingModels = false
                syncingModels = false
                if models.isEmpty { modelsError = error.localizedDescription }
                else {
                    modelsError = nil
                    modelSelectionNote = "Showing cached models — sync failed: \(error.localizedDescription)"
                }
            }
        }
    }

    func save() {
        let settings = currentSettings
        let key = trimmedKey
        if let issue = settings.validationError(token: key) {
            status = SettingsStatus(message: issue, isError: true)
            return
        }
        if key.isEmpty {
            AITokenStore.deleteToken(provider: provider, baseURL: settings.trimmedBaseURL.isEmpty ? provider.defaultBaseURL : settings.trimmedBaseURL)
        } else if !AITokenStore.saveToken(key, provider: provider, baseURL: settings.trimmedBaseURL.isEmpty ? provider.defaultBaseURL : settings.trimmedBaseURL) {
            status = SettingsStatus(message: "Could not save the API key to the protected token file.", isError: true)
            return
        }
        AISettingsStore.save(settings)
        baseURL = settings.trimmedBaseURL.isEmpty ? provider.defaultBaseURL : settings.trimmedBaseURL
        model = settings.trimmedModel
        apiKey = key
        loadedKey = key
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        modelSelectionNote = nil
        let selectedIsFree = models.first(where: { $0.id == model })?.isFree
        profiles = AIProfileStore.upsert(provider: provider, baseURL: baseURL, model: model, isFree: selectedIsFree)
        // Every compatible (OpenAI-compatible) endpoint saved here goes into
        // the compatible-providers list so it can be chosen again afterwards.
        if provider == .custom, !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           OpenAICompatibleProviderStore.saveEndpoint(baseURL: baseURL, model: model) != nil {
            compatibleProviders = OpenAICompatibleProviderStore.load()
        }
        let keyLine: String
        if key.isEmpty {
            keyLine = provider.requiresKey ? "API key: not saved (empty)" : "API key: not required for \(provider.rawValue)"
        } else if let savedFingerprint = AITokenStore.fingerprint(key) {
            keyLine = "API key: saved in protected file (ends in \(savedFingerprint))"
        } else {
            keyLine = "API key: saved in protected file"
        }
        savedAlertTitle = key.isEmpty ? "Provider saved" : "Provider & key saved"
        savedAlertMessage = "Provider: \(provider.rawValue)\n\(keyLine)\nModel: \(settings.trimmedModel)"
        status = SettingsStatus(message: "Saved — \(provider.rawValue) · \(settings.trimmedModel). Added to saved choices for prompts.", isError: false)
        showSavedAlert = true
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
        NotificationCenter.default.post(name: .aiProfilesChanged, object: nil)
    }

    func testConnection() {
        let settings = currentSettings
        let key = trimmedKey
        if provider == .codex {
            if CodexOAuth.isConnected() {
                refreshCodexState()
                self.status = SettingsStatus(message: codexOAuthStatus.summary + " Codex OAuth Responses API is ready.", isError: false)
                return
            }
            CodexCLI.invalidateStatusCache()
            let status = CodexCLI.status()
            self.status = SettingsStatus(message: status.summary, isError: !status.installed)
            return
        }
        if let issue = settings.validationError(token: key) {
            status = SettingsStatus(message: issue, isError: true)
            return
        }
        testing = true
        status = nil
        Task {
            do {
                _ = try await AgentClient(
                    timeoutIntervalForRequest: AgentClient.shortResourceTimeout,
                    timeoutIntervalForResource: AgentClient.shortResourceTimeout
                ).complete(
                    messages: [
                        AgentMessage(role: .system, content: "You are a connection test. Reply with the single word OK."),
                        AgentMessage(role: .user, content: "Reply with OK."),
                    ],
                    settings: settings,
                    token: key
                )
                if let suffix = AITokenStore.fingerprint(key) {
                    status = SettingsStatus(message: "Test token OK — \(provider.rawValue) responded; key ends in \(suffix).", isError: false)
                } else {
                    status = SettingsStatus(message: "Test OK — \(provider.rawValue) responded (no key required).", isError: false)
                }
            } catch {
                status = SettingsStatus(message: error.localizedDescription, isError: true)
            }
            testing = false
        }
    }

    func pasteKey() {
        guard let pasted = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty else { return }
        apiKey = pasted
        showKey = false
        status = SettingsStatus(message: "Key pasted — press Save to store it in the protected file.", isError: false)
    }

    func clearKey() {
        AITokenStore.deleteToken(provider: provider, baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? provider.defaultBaseURL : baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
        apiKey = ""
        loadedKey = ""
        storedKeyFingerprint = nil
        showKey = false
        status = SettingsStatus(message: "API key removed from the protected token file.", isError: false)
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
    }

}
