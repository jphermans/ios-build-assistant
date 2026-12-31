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
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appExperienceMode) private var experienceMode
    @ObservedObject private var filterState = SettingsFilterState.shared
    @State private var reduceMotion = AppMotion.isReduced
    @ObservedObject private var experience = AppExperienceModel.shared
    @ObservedObject private var preferences = AppPreferencesModel.shared
    @ObservedObject private var themeModel = AppThemeModel.shared
    @FocusState private var focusedField: Field?
    @State private var codexOAuthStatus = CodexOAuth.status()
    @State private var codexUsage: CodexUsage? = CodexUsage.cached()
    @State private var codexUsageError: String?
    @State private var loadingCodexUsage = false
    @State private var codexDeviceLogin: CodexDeviceLogin?
    @State private var codexLoginStatus = ""
    @State private var codexLoginError: String?
    @State private var showCodexLoginSheet = false
    @State private var codexLoginTask: Task<Void, Never>?
    @State private var selectedTab: SettingsTab
    @State private var modelsLoadedOnce = false
    @State private var provider: AIProviderKind = .openAI
    @State private var baseURL = AIProviderKind.openAI.defaultBaseURL
    @State private var model = ""
    @State private var apiKey = ""
    @State private var loadedKey = ""
    @State private var storedKeyFingerprint: String?
    @State private var showKey = false
    @State private var loaded = false
    @State private var testing = false
    @State private var status: SettingsStatus?
    @State private var appearanceMode = AppearanceStore.load()
    @State private var models: [ProviderModel] = []
    @State private var loadingModels = false
    @State private var modelsError: String?
    /// nil = not checked yet, true/false = local model server (Ollama/LM Studio)
    /// reachable or not, for the localhost endpoint currently selected above.
    @State private var localServerRunning: Bool? = nil
    /// Saved OpenAI-compatible providers (LM Studio, Ollama, vLLM, gateways —
    /// more can be added) so they can be chosen again from the provider card.
    @State private var compatibleProviders: [OpenAICompatibleProvider] = []
    /// True while a Start/Stop local server command is running.
    @State private var localServerBusy = false
    @State private var modelSelectionNote: String?
    @State private var showingModelPicker = false
    @State private var modelSearch = ""
    @State private var modelLoadID = UUID()
    @State private var showingProviderKeys = false
    @State private var showFreeOnlyModels = false
    @State private var profiles: [AIProfile] = []
    @State private var modelCategoryFilter: ModelCategory? = nil
    @State private var syncingModels = false
    @State private var modelCacheDate: Date?
    @State private var showSavedAlert = false
    @State private var savedAlertTitle = "Provider & key saved"
    @State private var savedAlertMessage = ""
    @State private var showFreeTokenAlert = false
    @State private var freeTokenAlertProvider: AIProviderKind = .openAI
    @State private var agentMemoryNotes = ""
    @State private var agentMemoryRuns: [AgentMemoryEntry] = []
    @State private var developerName = DeveloperIdentityStore().loadName()
    @State private var developerLogoPNG: Data? = DeveloperIdentityStore().loadLogoPNG()
    @State private var includeDeveloperIdentityInAbout = DeveloperIdentityStore().loadIncludeInAbout()
    @State private var organizationIdentifier = AppIdentityStore.loadOrganizationIdentifier()
    @State private var showMoreOptions = false
    @State private var confirmCleanProjectData = false

    init(initialTab: SettingsTab = .app) {
        _selectedTab = State(initialValue: initialTab)
    }

    private enum Field: Hashable {
        case baseURL, model, key
    }

    private struct SettingsStatus {
        let message: String
        let isError: Bool
    }

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var experiencePolicy: AppExperiencePolicy { AppExperiencePolicy(experienceMode) }

    private var currentSettings: AISettings {
        AISettings(provider: provider, baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines), model: model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// True when the endpoint currently edited above (or its provider default)
    /// points at this Mac — Ollama, LM Studio and other local model servers.
    /// The model picker then tags every model with "localhost".
    private var pickerEndpointIsLocalhost: Bool {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return AIProfile.isLocalhostBase(trimmed.isEmpty ? provider.defaultBaseURL : trimmed)
    }

    /// The local endpoint to probe ("" when the selected endpoint is remote).
    private var localServerProbeKey: String {
        guard pickerEndpointIsLocalhost else { return "" }
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return AIProfile.normalizedBase(trimmed.isEmpty ? provider.defaultBaseURL : trimmed)
    }

    /// Checks whether the selected localhost server (Ollama, LM Studio…) is
    /// actually running, so selecting a local model reports a stopped server
    /// immediately instead of failing at the next AI request.
    private func probeLocalServer() async {
        let key = localServerProbeKey
        guard !key.isEmpty else {
            localServerRunning = nil
            return
        }
        localServerRunning = nil
        let running = await LocalModelServer.isRunning(baseURL: key)
        if localServerProbeKey == key { localServerRunning = running }
    }

    private var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedModelInput: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canTest: Bool { !testing && currentSettings.validationError(token: trimmedKey) == nil }
    private var showsTestButton: Bool { !trimmedKey.isEmpty || !provider.requiresKey }
    private var testButtonTitle: String {
        if provider == .codex { return "Check Codex CLI" }
        if provider.requiresKey { return "Test Token" }
        return trimmedKey.isEmpty ? "Test Endpoint" : "Test Token"
    }

    private var providerBinding: Binding<AIProviderKind> {
        Binding(get: { provider }, set: { selectProvider($0) })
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

    private var settingsFilterBar: some View {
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

    private var appSettingsGuide: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 16 * appFontScale, weight: .semibold))
                .foregroundStyle(appAccent)
                .frame(width: 28, height: 28)
                .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Make the app feel like yours").appFont(.callout, weight: .semibold)
                Text("Appearance and preferences save immediately. Set your organization identifier once for future Bundle IDs and choose whether your developer name and logo are included in new apps’ About screens. Text, font sizes and reset options live under the collapsed drawer below in Advanced.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private var aiSettingsGuide: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "key.fill").foregroundStyle(appAccent)
                Text("Set up AI in four short steps").appFont(.callout, weight: .semibold)
                Spacer(minLength: 4)
            }
            HStack(alignment: .top, spacing: 10) {
                aiGuideStep("1", "Pick a provider", "OpenAI, OpenRouter, DeepSeek, Codex and more.")
                aiGuideStep("2", "Paste your API key", "Stored only in the protected SQLite tokens table.")
                aiGuideStep("3", "Pick a model", "Fetch the live list or type a model ID.")
                aiGuideStep("4", "Press Save", "Then choose the saved choice for each prompt. No automatic routing.")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private func aiGuideStep(_ number: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(number)
                    .font(.system(size: 9 * appFontScale, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Color.accentColor, in: Circle())
                Text(title).appFont(.caption, weight: .semibold)
            }
            Text(detail)
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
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

    private var settingsTitle: String {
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

    private var settingsSubtitle: String {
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

    private var settingsBadgeTitle: String {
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

    private var settingsBadgeIcon: String {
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

    private var tabHint: String {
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

    private var tabBar: some View {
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

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(get: { appearanceMode }, set: { mode in
            appearanceMode = mode
            AppearanceStore.save(mode)
            status = SettingsStatus(message: "Appearance set to \(mode.rawValue).", isError: false)
        })
    }

    private var fontSizeBinding: Binding<AppFontSize> {
        Binding(get: { preferences.prefs.fontSize }, set: { value in
            preferences.update { $0.fontSize = value }
            status = SettingsStatus(message: "Font size set to \(value.rawValue).", isError: false)
        })
    }

    private var logFontSizeBinding: Binding<LogFontSize> {
        Binding(get: { preferences.prefs.logFontSize }, set: { value in
            preferences.update { $0.logFontSize = value }
            status = SettingsStatus(message: "Log font size set to \(value.rawValue).", isError: false)
        })
    }

    private var confirmBeforeBuildBinding: Binding<Bool> {
        Binding(get: { preferences.prefs.confirmBeforeBuild }, set: { value in
            preferences.update { $0.confirmBeforeBuild = value }
            status = SettingsStatus(message: "Confirm before build turned \(value ? "on" : "off").", isError: false)
        })
    }

    private var autoOpenOutputBinding: Binding<Bool> {
        Binding(get: { preferences.prefs.autoOpenOutput }, set: { value in
            preferences.update { $0.autoOpenOutput = value }
            status = SettingsStatus(message: "Reveal output after build turned \(value ? "on" : "off").", isError: false)
        })
    }

    private var textPanel: some View {
        panel("Text & display", icon: "textformat.size") {
            VStack(alignment: .leading, spacing: 12) {
                fieldLabel("Font size")
                Picker("Font size", selection: fontSizeBinding) {
                    ForEach(AppFontSize.allCases) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 430)
                .help("Scales the interface text across every window immediately. Default follows the system text size.")

                fieldLabel("Build log & Agent output")
                Picker("Build log and Agent output font size", selection: logFontSizeBinding) {
                    ForEach(LogFontSize.allCases) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 330)
                .help("Changes the monospaced text in Build Log and the New Project Agent output panel.")
            }
        }
    }

    private var behaviorPanel: some View {
        panel("Build behavior", icon: "hammer") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Confirm before starting a build", isOn: confirmBeforeBuildBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Show a summary of your build choices before the build starts when pressing Build. When off, Build starts immediately.")
                Toggle("Reveal output folder after a successful build", isOn: autoOpenOutputBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Open the timestamped run folder in Finder automatically when a build completes.")
            }
        }
    }

    private var moreOptionsPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { showMoreOptions.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Label("Text, display & reset", systemImage: "slider.horizontal.3").appFont(.headline)
                    Spacer()
                    Text(showMoreOptions ? "Hide" : "Show").appFont(.caption).foregroundStyle(.secondary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10 * appFontScale, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(showMoreOptions ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Text, display and reset options")
            .accessibilityHint(showMoreOptions ? "Collapse" : "Expand")
            if showMoreOptions {
                Divider().opacity(0.6)
                textPanel
                resetPanel
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private var resetPanel: some View {
        panel("Reset", icon: "arrow.counterclockwise") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Button("Reset App Settings") { resetAppSettings() }
                    Text("Appearance, fonts and build behavior only. Developer identity and AI settings are kept.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 12) {
                    Button("Clean Project Data…") { confirmCleanProjectData = true }
                        .help("Clear the New Project autosave, saved app icons and AI edit/fix backups so you can start completely fresh.")
                    Text("Clears the New Project autosave, saved app icons and AI edit/fix backups only. App Settings, AI Settings, tokens, saved provider/model choices, developer identity, Skills and MCP settings are kept.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func resetAppSettings() {
        appearanceMode = .system
        AppearanceStore.save(.system)
        AppearanceStore.apply(.system)
        themeModel.theme = .midnight
        preferences.update { $0 = AppPreferences() }
        status = SettingsStatus(message: "App settings and theme reset to defaults.", isError: false)
    }

    private var developerPanel: some View {
        panel("Developer identity", icon: "person.crop.circle") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Developer")
                TextField("Developer or studio name", text: $developerName)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 420)
                    .accessibilityLabel("Developer")
                    .onChange(of: developerName) { _, newValue in
                        let store = DeveloperIdentityStore()
                        guard newValue != store.loadName() else { return }
                        store.saveName(newValue)
                        status = SettingsStatus(
                            message: newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Developer name cleared." : "Developer name saved.",
                            isError: false
                        )
                    }
                Text("Saved immediately · included in .iosproject drafts and auto-save.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Include developer name and logo in new apps’ About screen", isOn: $includeDeveloperIdentityInAbout)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("When on, New Project adds the saved developer name and logo to generated SwiftUI starter apps and instructs the AI to include an About screen with this identity. Turn off to create apps without a developer credit or logo.")
                    .onChange(of: includeDeveloperIdentityInAbout) { _, newValue in
                        DeveloperIdentityStore().saveIncludeInAbout(newValue)
                        status = SettingsStatus(message: newValue ? "Developer name and logo will be included in new apps’ About screen." : "Developer name and logo will not be included in new apps.", isError: false)
                        NotificationCenter.default.post(name: .developerIdentityChanged, object: nil)
                    }
                Text(includeDeveloperIdentityInAbout
                     ? "New apps include your developer name\(developerLogoPNG == nil ? "" : " and logo") in their About screen. Toggle off if you want apps without developer branding."
                     : "New apps will not include a developer credit or logo. Your saved name and logo stay here for later.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                fieldLabel("Developer logo")
                HStack(alignment: .center, spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                        if let data = developerLogoPNG, let image = NSImage(data: data) {
                            Image(nsImage: image)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .padding(8)
                        } else {
                            Image(systemName: "photo")
                                .font(.system(size: 24 * appFontScale, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 70, height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                    .accessibilityLabel(developerLogoPNG == nil ? "No developer logo selected" : "Developer logo preview")

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Button(developerLogoPNG == nil ? "Choose Logo…" : "Replace…") { chooseDeveloperLogo() }
                            Button("Remove") { removeDeveloperLogo() }
                                .disabled(developerLogoPNG == nil)
                        }
                        Text(developerLogoPNG == nil
                             ? "PNG or JPG · saved in the settings SQLite database, never in logs."
                             : "Saved in the settings SQLite database · never in logs.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var appIdentityPanel: some View {
        panel("App identity", icon: "number.circle.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Set your organization identifier once and every new app uses it for the Bundle ID (organization identifier + app name). Saved in settings.sqlite3 for later use. Example: com.yourname → com.yourname.MyApp.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                fieldLabel("Organization identifier (Bundle ID prefix)")
                HStack(spacing: 8) {
                    TextField(AppIdentityStore.defaultOrganization, text: $organizationIdentifier)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                        .accessibilityLabel("Organization identifier")
                        .help("Reverse-DNS prefix such as com.yourname or io.studio. Lowercase letters, digits, dots and hyphens; at least one dot.")
                        .onChange(of: organizationIdentifier) { _, newValue in
                            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard AppIdentityStore.isValidOrganization(trimmed) else { return }
                            if AppIdentityStore.saveOrganizationIdentifier(trimmed) {
                                status = SettingsStatus(message: "Organization identifier saved: \(trimmed). New apps use \(trimmed).YourApp.", isError: false)
                            }
                        }
                    Button("Use com.example") {
                        organizationIdentifier = AppIdentityStore.defaultOrganization
                        AppIdentityStore.resetOrganizationIdentifier()
                        status = SettingsStatus(message: "Organization identifier reset to com.example.", isError: false)
                    }
                    .controlSize(.small)
                    .disabled(organizationIdentifier == AppIdentityStore.defaultOrganization)
                }
                HStack(spacing: 6) {
                    Image(systemName: AppIdentityStore.isValidOrganization(organizationIdentifier) ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(AppIdentityStore.isValidOrganization(organizationIdentifier) ? Color.green : Color.orange)
                        .appFont(.caption)
                    Text(AppIdentityStore.isValidOrganization(organizationIdentifier)
                         ? "Bundle ID preview: \(organizationIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)).YourApp"
                         : "Use a valid reverse-DNS prefix such as com.yourname or io.studio (letters, digits, dots and hyphens, at least one dot).")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func chooseDeveloperLogo() {
        let panel = NSOpenPanel()
        panel.title = "Choose Developer Logo"
        panel.message = "Choose a PNG or JPG logo. It is stored in Application Support, not in generated project files or logs."
        panel.prompt = "Use Logo"
        panel.allowedContentTypes = DeveloperIdentityStore.allowedLogoTypes()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let png = try DeveloperIdentityStore().setLogo(from: url)
            developerLogoPNG = png
            status = SettingsStatus(message: "Developer logo saved to Application Support.", isError: false)
        } catch {
            status = SettingsStatus(message: "Could not use developer logo: \(error.localizedDescription)", isError: true)
        }
    }

    private func removeDeveloperLogo() {
        DeveloperIdentityStore().removeLogo()
        developerLogoPNG = nil
        status = SettingsStatus(message: "Developer logo removed.", isError: false)
    }

    private var experienceSetupPanel: some View {
        panel("Setup mode", icon: "person.2.wave.2") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Choose how much of the app you want to see. Both modes share the same projects, AI keys and saved settings; nothing is deleted when you switch. Easy hides technical tabs and build tweaks; Advanced shows everything.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 10) {
                    ForEach(AppExperienceMode.allCases) { mode in
                        let selected = experience.mode == mode
                        Button {
                            experience.setMode(mode)
                            selectedTab = .app
                            showMoreOptions = false
                            status = SettingsStatus(message: "Setup mode set to \(mode.shortTitle).", isError: false)
                        } label: {
                            HStack(alignment: .top, spacing: 9) {
                                Image(systemName: mode.icon)
                                    .foregroundStyle(selected ? appAccent : .secondary)
                                    .font(.system(size: 16 * appFontScale, weight: .semibold))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.title).appFont(.callout, weight: .semibold)
                                    Text(mode == .easy ? "Beginner — essentials only" : "Experienced — every setting and tool")
                                        .appFont(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(appAccent)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? appAccent.opacity(0.12) : .primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(selected ? appAccent.opacity(0.55) : .primary.opacity(0.08), lineWidth: selected ? 1.4 : 1))
                        }
                        .buttonStyle(.plain)
                        .help(mode.summary)
                        .accessibilityLabel("\(mode.title) setup mode\(selected ? ", selected" : "")")
                    }
                }
                if experiencePolicy.isEasy {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundStyle(appAccent).appFont(.caption)
                        Text("Easy keeps App, AI and Publish settings. MCP, Terminal, Skills, External Agents, Automation, Build overrides and Tools are hidden. Switch to Advanced whenever you need them — your saved advanced settings are kept.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Button("Switch to Advanced") {
                            experience.setMode(.advanced)
                            status = SettingsStatus(message: "Setup mode set to Advanced.", isError: false)
                        }
                        .controlSize(.small)
                        .help("Show every settings tab, build tweak and agent tool")
                    }
                    .padding(9)
                    .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(appAccent.opacity(0.16)))
                }
            }
        }
    }

    private var easyTextSizePanel: some View {
        panel("Text size", icon: "textformat.size") {
            VStack(alignment: .leading, spacing: 9) {
                fieldLabel("Font size")
                Picker("Font size", selection: fontSizeBinding) {
                    ForEach(AppFontSize.allCases) { size in
                        Text(size.rawValue).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 430)
                .help("Scales the interface text across every window immediately. Default follows the system text size.")
                Text("Build log font size, reset options and developer cleanup controls are available in Advanced mode.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var easyAIAdvancedNote: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "lock.shield").foregroundStyle(appAccent).appFont(.callout)
            VStack(alignment: .leading, spacing: 2) {
                Text("Advanced AI options are hidden in Easy mode")
                    .appFont(.caption, weight: .semibold)
                Text("Compatible provider endpoints, fallback chain, Codex CLI login/usage and multiple saved profiles are available in Advanced. The provider, key and model above are all you need to create and edit apps.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("Switch to Advanced") {
                experience.setMode(.advanced)
                status = SettingsStatus(message: "Setup mode set to Advanced.", isError: false)
            }
            .controlSize(.small)
        }
        .padding(11)
        .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(appAccent.opacity(0.14)))
    }

    private var appearancePanel: some View {
        panel("Appearance", icon: "circle.lefthalf.filled") {
            VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 14) {
                Picker("Appearance", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 300)
                Text(appearanceMode == .system ? "Follows macOS. Changes apply to every window immediately." : "\(appearanceMode.rawValue) mode applies to every window immediately.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Toggle(isOn: $reduceMotion) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reduce motion").appFont(.caption, weight: .semibold)
                    Text("Turn off card, palette and sheet animations across the app (saved in settings.sqlite3).").appFont(.caption2).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .onChange(of: reduceMotion) { _, value in
                AppMotion.isReduced = value
                status = SettingsStatus(message: value ? "Reduce motion is on." : "Reduce motion is off.", isError: false)
            }
            .accessibilityLabel("Reduce motion")
            }
        }
    }

    private var themePanel: some View {
        panel("Theme", icon: "paintpalette.fill") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Pick a colour theme for the whole app. Your choice is saved in settings.sqlite3 and restored the next time you open the app. Appearance above still decides whether the light or dark palette is shown.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 9)], alignment: .leading, spacing: 9) {
                    ForEach(AppTheme.allCases) { theme in
                        let selected = themeModel.theme == theme
                        Button {
                            themeModel.theme = theme
                            status = SettingsStatus(message: "Theme set to \(theme.title) and saved.", isError: false)
                        } label: {
                            HStack(spacing: 9) {
                                ZStack(alignment: .bottom) {
                                    HStack(spacing: 0) {
                                        Rectangle().fill(theme.darkCanvas)
                                        Rectangle().fill(theme.lightCanvas)
                                    }
                                    HStack(spacing: 0) {
                                        Rectangle().fill(theme.accentColor)
                                        Rectangle().fill(theme.accentForeground(for: .dark))
                                        Rectangle().fill(theme.accentForeground(for: .light))
                                    }
                                    .frame(height: 9)
                                }
                                .frame(width: 58, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.18)))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(theme.title).appFont(.callout, weight: .semibold)
                                    Text(theme.subtitle)
                                        .appFont(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 2)
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(appAccent)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? appAccent.opacity(0.12) : .primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(selected ? appAccent.opacity(0.55) : .primary.opacity(0.08), lineWidth: selected ? 1.4 : 1))
                        }
                        .buttonStyle(.plain)
                        .help("\(theme.title) — \(theme.subtitle). Saved to settings.sqlite3 and restored on restart.")
                        .accessibilityLabel("\(theme.title) theme\(selected ? ", selected" : "")")
                    }
                }
            }
        }
    }

    // MARK: - AI Settings: explicit provider/model choices

    private func aiCard<Content: View>(_ title: String, icon: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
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

    private func aiLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14.5 * appFontScale, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.86))
    }

    private func aiBody(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.86))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
    }

    private func aiCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.68))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(1.5)
    }

    private var aiProviderCard: some View {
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

    private var codexCard: some View {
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

    private func codexUsageRow(_ window: CodexUsageWindow?, fallbackTitle: String) -> some View {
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

    private var codexLoginSheet: some View {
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

    private func refreshCodexState() {
        codexOAuthStatus = CodexOAuth.status()
        codexUsage = CodexUsage.cached()
    }

    private func startCodexLogin() {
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
    private func refreshCodexWhenOpeningAISettings() {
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
    private func chooseCompatiblePreset(_ preset: CompatibleProviderPreset) {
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
    private func chooseSavedCompatibleProvider(_ saved: OpenAICompatibleProvider) {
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
    private func useOpenAICompatibleProvider(_ custom: OpenAICompatibleProvider) {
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

    private func loadCodexUsage() {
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

    private var aiProfilesCard: some View {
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

    private var aiModelStatusRow: some View {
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

    private var localServerStatusText: String {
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
    private var localServerCommands: LocalModelServer.ServerCommands? {
        LocalModelServer.commands(forBaseURL: localServerProbeKey)
    }

    /// Starts the selected local server (LM Studio / Ollama) and waits until
    /// it answers, so it can be used immediately.
    private func startLocalServer() {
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
    private func stopLocalServer() {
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
    private var localModelMemoryAdviceText: String {
        let advice = LocalModelServer.memoryAdvice()
        let context = advice.recommendedContext >= 1024 ? "\(advice.recommendedContext / 1024)k" : "\(advice.recommendedContext)"
        return "This Mac has \(advice.totalGB) GB memory — comfortable with quantized (q4) models up to \(advice.comfortableModelB)B; \(advice.tightModelB)B fits when the Mac is otherwise idle. Set the context to \(context) or less (Ollama: num_ctx; LM Studio: context length), run one request at a time (OLLAMA_NUM_PARALLEL=1), and close large apps such as Xcode while the model works."
    }

    private var modelPlaceholder: String {
        if loadingModels && models.isEmpty { return "Loading models…" }
        if provider == .codex { return "Codex model ID (optional — automatic when empty for ChatGPT sign-in)" }
        return provider == .custom ? "Model ID (e.g. llama3.2)" : "Choose or type a model ID"
    }

    private var modelStatusIcon: String {
        if modelsError != nil { return "exclamationmark.triangle.fill" }
        if models.isEmpty { return "info.circle" }
        return "checkmark.circle.fill"
    }

    private var modelStatusIconColor: Color {
        if modelsError != nil { return .orange }
        if models.isEmpty { return .secondary }
        return .green
    }

    private var modelStatusText: String {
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

    private var visibleModels: [ProviderModel] {
        var result = models
        if let category = modelCategoryFilter {
            result = result.filter { $0.category == category }
        }
        if showFreeOnlyModels {
            result = result.filter { $0.isFree == true }
        }
        return result
    }

    private var filteredModels: [ProviderModel] {
        let query = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = query.isEmpty ? visibleModels : visibleModels.filter { $0.searchText.contains(query) }
        return base.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    private var modelPickerPopover: some View {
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

    private func modelPickerRow(_ item: ProviderModel) -> some View {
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

    private func chooseModel(_ id: String) {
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
    private func alertIfFreeTierHasNoToken(provider kind: AIProviderKind) {
        guard kind.requiresKey else { return }
        let hasEntered = !trimmedKey.isEmpty
        let hasStored = AITokenStore.hasToken(account: kind.rawValue)
        guard !hasEntered && !hasStored else { return }
        freeTokenAlertProvider = kind
        showFreeTokenAlert = true
    }

    private func modelCategoryBadge(_ category: ModelCategory) -> some View {
        Label(category.rawValue, systemImage: category.symbolName)
            .font(.system(size: 10.5 * appFontScale, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func useProfile(_ profile: AIProfile) {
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

    private var footer: some View {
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

    private var footerStatus: some View {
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

    private var footerHint: String {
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

    private var keyStatus: String {
        if let fingerprint = storedKeyFingerprint {
            if trimmedKey == loadedKey { return "Stored in protected file · ends in \(fingerprint)" }
            if trimmedKey.isEmpty { return "Key cleared — press Save to remove it from the protected file." }
            return "New key entered — press Save to store it in the protected file."
        }
        if !trimmedKey.isEmpty { return "Key entered — press Save to store it in the protected file." }
        if !provider.requiresKey { return "No API key — fine for local endpoints." }
        return "No key stored for \(provider.rawValue)."
    }

    private var statusIconName: String {
        if storedKeyFingerprint != nil, trimmedKey == loadedKey, !trimmedKey.isEmpty { return "checkmark.seal.fill" }
        if !trimmedKey.isEmpty { return "key.fill" }
        if !provider.requiresKey { return "checkmark.seal" }
        return "key"
    }

    private var statusColor: Color {
        if storedKeyFingerprint != nil, trimmedKey == loadedKey, !trimmedKey.isEmpty { return .green }
        if !trimmedKey.isEmpty { return .accentColor }
        return .secondary
    }

    private func load() {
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

    private func selectProvider(_ newProvider: AIProviderKind) {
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
    private func applyModelSelection(fetched: [ProviderModel], requestedProvider: AIProviderKind, desired: String) {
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
    private func loadModels(settings override: AISettings? = nil, token overrideToken: String? = nil, current: String? = nil, forceRefresh: Bool = false) {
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

    private func save() {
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

    private func testConnection() {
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

    private func pasteKey() {
        guard let pasted = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty else { return }
        apiKey = pasted
        showKey = false
        status = SettingsStatus(message: "Key pasted — press Save to store it in the protected file.", isError: false)
    }

    private func clearKey() {
        AITokenStore.deleteToken(provider: provider, baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? provider.defaultBaseURL : baseURL.trimmingCharacters(in: .whitespacesAndNewlines))
        apiKey = ""
        loadedKey = ""
        storedKeyFingerprint = nil
        showKey = false
        status = SettingsStatus(message: "API key removed from the protected token file.", isError: false)
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).appFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    private func panel<Content: View>(_ title: String, icon: String, defaultExpanded: Bool = true, @ViewBuilder content: () -> Content) -> some View {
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
