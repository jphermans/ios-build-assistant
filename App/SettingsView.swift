import SwiftUI
import AppKit

extension Notification.Name {
    static let aiSettingsChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.aiSettingsChanged")
    static let settingsTabRequested = Notification.Name("io.jphsystems.IOSBuildAssistant.settingsTabRequested")
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case app = "App"
    case ai = "AI"
    case mcp = "MCP"
    case skills = "Skills"

    var id: String { rawValue }
}

@MainActor struct SettingsView: View {
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appFontScale) private var appFontScale
    @ObservedObject private var preferences = AppPreferencesModel.shared
    @FocusState private var focusedField: Field?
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
    @State private var modelSelectionNote: String?
    @State private var showingModelPicker = false
    @State private var modelSearch = ""
    @State private var modelLoadID = UUID()
    @State private var keyDebounce: DispatchWorkItem?
    @State private var freeModelsOnly = UserDefaults.standard.bool(forKey: "ai.freeModelsOnly.v1")
    @State private var autoSwitchFreeModels = FreeModelRouterStore.isEnabled
    @State private var crossProviderFreeModels = FreeModelRouterStore.crossProviderEnabled
    @State private var routerModels: [String] = []
    @State private var quotaRevision = 0
    @State private var paidTiers: [PaidTierConfig] = []
    @State private var newPaidProvider: AIProviderKind = .openAI
    @State private var newPaidModel = ""
    @State private var paidTierModels: [ProviderModel] = []
    @State private var paidTierLoadingModels = false
    @State private var paidTierModelsError: String?
    @State private var paidTierModelLoadID = UUID()
    @State private var showingFreeRouter = false
    @State private var showingProviderKeys = false
    @State private var showingPaidModels = false
    @State private var aiPaidTiers: [PaidTierConfig] = PaidTierStore.load()
    @State private var modelCategoryFilter: ModelCategory? = nil
    @State private var helperProvider: AIProviderKind?
    @State private var helperBaseURL = ""
    @State private var helperModelID = ""
    @State private var helperModels: [ProviderModel] = []
    @State private var helperLoadingModels = false
    @State private var helperModelsError: String?
    @State private var helperModelLoadID = UUID()
    @State private var routeSmallEditsToHelper = true
    @State private var agentMemoryNotes = ""
    @State private var agentMemoryRuns: [AgentMemoryEntry] = []
    @State private var developerName = DeveloperIdentityStore().loadName()
    @State private var developerLogoPNG: Data? = DeveloperIdentityStore().loadLogoPNG()
    @State private var showMoreOptions = false
    @State private var confirmCleanProjectData = false

    private static let freeModelsKey = "ai.freeModelsOnly.v1"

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
        appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0)
    }

    private var currentSettings: AISettings {
        var settings = AISettings(provider: provider, baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines), model: model.trimmingCharacters(in: .whitespacesAndNewlines))
        settings.helperProvider = helperProvider
        settings.helperModelID = helperProvider == nil ? nil : helperModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicitBase = helperBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.helperBaseURL = helperProvider == nil ? nil : (explicitBase.isEmpty ? nil : explicitBase)
        settings.routeSmallEditsToHelper = routeSmallEditsToHelper
        return settings
    }

    private var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedModelInput: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canTest: Bool { !testing && currentSettings.validationError(token: trimmedKey) == nil }
    private var showsTestButton: Bool { !trimmedKey.isEmpty || !provider.requiresKey }
    private var testButtonTitle: String {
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
                    if selectedTab == .app {
                        appearancePanel
                        developerPanel
                        behaviorPanel
                        moreOptionsPanel
                    } else if selectedTab == .ai {
                        aiFreeCard
                        aiPaidCard
                    } else if selectedTab == .mcp {
                        MCPSettingsView()
                    } else {
                        SkillsSettingsView()
                    }
                }
                .padding(18)
                .frame(maxWidth: 1000, alignment: .leading)
                .frame(maxWidth: .infinity)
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
                status = SettingsStatus(message: "Project data cleaned — autosave, saved app icons and AI edit backups cleared. App, AI, router and developer settings were kept.", isError: false)
            }
        } message: {
            Text("Clears the New Project autosave, saved app icons and AI edit/fix backups so you can start completely fresh. App Settings, AI Settings, tokens, router/helper configuration, developer identity, Skills and MCP settings are kept.")
        }
        .sheet(isPresented: $showingFreeRouter) {
            FreeRouterView()
        }
        .sheet(isPresented: $showingProviderKeys) {
            ProviderKeysView()
        }
        .sheet(isPresented: $showingPaidModels, onDismiss: { aiPaidTiers = PaidTierStore.load() }) {
            PaidModelsView()
        }
        .task { load() }
        .onReceive(NotificationCenter.default.publisher(for: .freeQuotaChanged)) { _ in
            quotaRevision += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabRequested)) { notification in
            if let raw = notification.object as? String, let tab = SettingsTab(rawValue: raw) {
                selectedTab = tab
            }
        }
        .onChange(of: selectedTab) { _, newTab in
            status = nil
            guard newTab == .ai, loaded else { return }
            if let hp = helperProvider, helperModels.isEmpty, !helperLoadingModels { loadHelperModels(for: hp) }
            guard !modelsLoadedOnce, !loadingModels else { return }
            loadModels(settings: currentSettings, token: trimmedKey, current: model)
        }
        .onChange(of: trimmedKey) { _, newKey in
            keyDebounce?.cancel()
            guard !loadingModels, models.isEmpty, provider.requiresKey, !newKey.isEmpty else { return }
            let work = DispatchWorkItem {
                guard trimmedKey == newKey else { return }
                loadModels(settings: currentSettings, token: newKey, current: model)
            }
            keyDebounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        }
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
                Text(settingsTitle).appFont(.title2, weight: .bold)
                Text(settingsSubtitle)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Label(settingsBadgeTitle, systemImage: settingsBadgeIcon)
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var settingsTitle: String {
        switch selectedTab {
        case .app: return "App Settings"
        case .ai: return "AI Settings"
        case .mcp: return "MCP Servers"
        case .skills: return "Agent Skills"
        }
    }

    private var settingsSubtitle: String {
        switch selectedTab {
        case .app: return "Application appearance, developer identity and preferences."
        case .ai: return "Choose your free provider and model, enter its key, and manage paid models separately."
        case .mcp: return "Model Context Protocol servers that supply current docs to the coding agent."
        case .skills: return "Reusable SKILL.md instructions injected into the coding agent during Create with AI."
        }
    }

    private var settingsBadgeTitle: String {
        switch selectedTab {
        case .app: return "App"
        case .ai: return "BYOK"
        case .mcp: return "MCP"
        case .skills: return "Skills"
        }
    }

    private var settingsBadgeIcon: String {
        switch selectedTab {
        case .app: return "gearshape.fill"
        case .ai: return "key.fill"
        case .mcp: return "puzzlepiece.extension.fill"
        case .skills: return "book.closed.fill"
        }
    }

    private var tabHint: String {
        switch selectedTab {
        case .app: return "Applied immediately to every window."
        case .ai: return "Free provider, model and key are stored on Save."
        case .mcp: return "Tokens are stored in the protected file; server switches save immediately."
        case .skills: return "SKILL.md files are saved immediately; toggles apply to the next generation."
        }
    }

    private var tabBar: some View {
        HStack(spacing: 12) {
            Picker("Setup", selection: $selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 380)
            .accessibilityLabel("Settings area")
            Spacer(minLength: 8)
            Text(tabHint)
                .appFont(.caption)
                .foregroundStyle(.secondary)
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
                    Text("Clears the New Project autosave, saved app icons and AI edit/fix backups only. App Settings, AI Settings, tokens, router/helper configuration, developer identity, Skills and MCP settings are kept.")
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
        preferences.update { $0 = AppPreferences() }
        status = SettingsStatus(message: "App settings reset to defaults.", isError: false)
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
                             ? "PNG or JPG · saved in Application Support, not UserDefaults or logs."
                             : "Saved in Application Support/Developer/DeveloperLogo.png · not in UserDefaults or logs.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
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

    private var appearancePanel: some View {
        panel("Appearance", icon: "circle.lefthalf.filled") {
            HStack(alignment: .center, spacing: 14) {
                Picker("Appearance", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                Text(appearanceMode == .system ? "Follows macOS. Changes apply to every window immediately." : "\(appearanceMode.rawValue) mode applies to every window immediately.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - AI Settings: simple Free / Paid cards

    private func aiCard<Content: View>(_ title: String, icon: String, tint: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(tint).font(.system(size: 17 * appFontScale, weight: .semibold))
                Text(title).font(.system(size: 16 * appFontScale, weight: .bold))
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
            .font(.system(size: 12.5 * appFontScale, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.86))
    }

    private func aiBody(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.86))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
    }

    private func aiCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.68))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(1.5)
    }

    private var aiFreeCard: some View {
        aiCard("Free providers & models", icon: "leaf.fill", tint: .green) {
            VStack(alignment: .leading, spacing: 11) {
                aiBody("Apps are created, edited and fixed with free providers and free models only. Paid providers and models are on the separate Paid card below and always require your approval.")
                aiLabel("Free provider")
                Picker("Free provider", selection: providerBinding) {
                    ForEach(freeProviderChoices) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .accessibilityLabel("Free provider")
                if provider == .custom {
                    aiLabel("Base URL")
                    TextField(provider.defaultBaseURL, text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13 * appFontScale))
                        .accessibilityLabel("Base URL")
                        .focused($focusedField, equals: .baseURL)
                        .onSubmit { loadModels(settings: currentSettings, token: trimmedKey, current: model) }
                }
                if let providerQuota = providerPoolQuota {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: providerQuota.symbolName).foregroundStyle(quotaColor(providerQuota))
                        Text("\(providerQuota.statusText()). \(provider.rawValue) free models are skipped until then; cross-provider fallback tries other free providers with saved keys.")
                            .font(.system(size: 12 * appFontScale))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                aiLabel("Free model")
                HStack(spacing: 6) {
                    if let quota = selectedQuota {
                        Image(systemName: quota.symbolName)
                            .foregroundStyle(quotaColor(quota))
                            .help(quota.detailText())
                            .accessibilityLabel(quota.statusText())
                    }
                    TextField(modelPlaceholder, text: $model)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13 * appFontScale, design: .monospaced))
                        .accessibilityLabel("Free model")
                        .focused($focusedField, equals: .model)
                    Button { showingModelPicker = true } label: {
                        Label("Browse…", systemImage: "list.bullet")
                    }
                    .controlSize(.regular)
                    .disabled(visibleModels.isEmpty)
                    .help(visibleModels.isEmpty ? "Load free models from the provider first" : "Search the \(visibleModels.count) free models loaded from \(provider.rawValue)")
                    .popover(isPresented: $showingModelPicker, arrowEdge: .bottom) { modelPickerPopover }
                }
                aiModelStatusRow
                aiCaption(provider == .custom ? "Custom endpoints may be local/free. Use the Paid card for paid providers and models." : "Only free models are listed here — from the FreeLLMAPI free catalog or the provider's free pricing/flags. Code/Image/Other badges and the type filter are in Browse….")
                Divider().opacity(0.45)
                aiLabel("API key for \(provider.rawValue)")
                HStack(spacing: 7) {
                    Group {
                        if showKey {
                            TextField(provider.keyPlaceholder, text: $apiKey)
                        } else {
                            SecureField(provider.keyPlaceholder, text: $apiKey)
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13 * appFontScale))
                    .accessibilityLabel("API key")
                    .focused($focusedField, equals: .key)
                    Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }
                        .buttonStyle(.borderless)
                        .help(showKey ? "Hide API key" : "Show API key")
                        .accessibilityLabel(showKey ? "Hide API key" : "Show API key")
                    Button("Paste") { pasteKey() }
                        .controlSize(.small)
                    if !apiKey.isEmpty || storedKeyFingerprint != nil {
                        Button("Clear") { clearKey() }
                            .controlSize(.small)
                    }
                }
                HStack(alignment: .center, spacing: 7) {
                    Image(systemName: statusIconName).foregroundStyle(statusColor)
                    Text(keyStatus)
                        .font(.system(size: 12 * appFontScale))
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
                aiCaption("Keys are stored only in the protected owner-only file ai-tokens.json (mode 0600) in Application Support. They never appear in project files, logs or UserDefaults.")
                Divider().opacity(0.45)
                HStack(spacing: 8) {
                    Button { showingFreeRouter = true } label: {
                        Label("Open Free Router…", systemImage: "bolt.horizontal.circle")
                    }
                    .controlSize(.regular)
                    .help("Open the Free Router view: task/prompt selection, ranked free models, usage dashboard and Select & Speak")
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

    private var aiModelStatusRow: some View {
        HStack(alignment: .top, spacing: 8) {
            if loadingModels {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: modelStatusIcon)
                    .foregroundStyle(modelStatusIconColor)
                    .font(.system(size: 13 * appFontScale, weight: .semibold))
                    .frame(width: 16, height: 16)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(modelStatusText)
                    .font(.system(size: 12.5 * appFontScale))
                    .foregroundStyle(modelsError != nil ? Color.orange : Color.primary.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
                if !models.isEmpty {
                    if visibleModels.isEmpty {
                        Text("No free models are currently listed by \(provider.rawValue).")
                            .font(.system(size: 12 * appFontScale))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !trimmedModelInput.isEmpty, !visibleModels.contains(where: { $0.id == trimmedModelInput }) {
                        Text("Not in the loaded free list — choose a loaded free model or press Load Models.")
                            .font(.system(size: 12 * appFontScale))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let note = modelSelectionNote {
                        Text(note)
                            .font(.system(size: 12 * appFontScale))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let quota = selectedQuota, !trimmedModelInput.isEmpty {
                    Text("\(quota.statusText()). \(quota.reason) The agent switches to the next free model or free fallback provider.")
                        .font(.system(size: 12 * appFontScale))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            Button { loadModels(settings: currentSettings, token: trimmedKey, current: model) } label: {
                Label(loadingModels ? "Loading…" : "Load Models", systemImage: "arrow.clockwise")
            }
            .controlSize(.regular)
            .disabled(loadingModels || testing)
            .help("Fetch the free model list from \(provider.rawValue)")
        }
    }

    private var aiPaidCard: some View {
        let tiers = aiPaidTiers
        return aiCard("Paid providers & models", icon: "creditcard.fill", tint: .orange) {
            VStack(alignment: .leading, spacing: 10) {
                aiBody("Paid providers and paid models are configured separately from the free card. They are never used silently: after every free model and free provider is exhausted, the app asks your approval and shows your paid tiers in order.")
                if tiers.isEmpty {
                    aiCaption("No paid tiers configured yet. Open Paid Models… to add one when you want an option after free tokens are exhausted.")
                } else {
                    VStack(alignment: .leading, spacing: 5) {
                        aiLabel("Configured paid tiers (in order)")
                        ForEach(Array(tiers.enumerated()), id: \.element.id) { index, tier in
                            HStack(spacing: 7) {
                                Text("\(index + 1).").font(.system(size: 12.5 * appFontScale, weight: .semibold)).foregroundStyle(.secondary).frame(width: 22, alignment: .trailing)
                                Image(systemName: "creditcard.fill").foregroundStyle(.orange).font(.system(size: 12 * appFontScale))
                                Text(tier.label).font(.system(size: 13 * appFontScale, weight: .medium))
                                Spacer()
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                HStack(spacing: 8) {
                    Button { showingPaidModels = true } label: {
                        Label("Open Paid Models…", systemImage: "creditcard")
                    }
                    .controlSize(.regular)
                    .help("Open the separate Paid Providers & Models view to add, reorder or remove paid tiers")
                    Button { showingProviderKeys = true } label: {
                        Label("All providers & API keys…", systemImage: "key.horizontal")
                    }
                    .controlSize(.regular)
                    .help("Enter API keys for paid providers here (keys are stored in the protected token file)")
                    Spacer()
                }
                aiCaption("Paid models always require approval before use. Paid provider API keys are entered on All Providers & API Keys; paid tiers are saved immediately in the separate Paid Models view.")
            }
        }
    }

    private var providerPanel: some View {
        panel("Provider", icon: "cpu") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Provider")
                Picker("Free provider", selection: providerBinding) {
                    ForEach(freeProviderChoices) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Provider")
                if let providerQuota = providerPoolQuota {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: providerQuota.symbolName)
                            .foregroundStyle(quotaColor(providerQuota))
                            .help(providerQuota.detailText())
                        Text("\(providerQuota.statusText()). \(provider.rawValue) free models are skipped until then; cross-provider fallback tries other providers with saved keys.")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                fieldLabel("Base URL")
                TextField(provider.defaultBaseURL, text: $baseURL)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Base URL")
                    .focused($focusedField, equals: .baseURL)
                    .onSubmit { loadModels(settings: currentSettings, token: trimmedKey, current: model) }
                Text(provider.baseURLHint)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)

                fieldLabel("Model")
                HStack(spacing: 6) {
                    if let quota = selectedQuota {
                        Image(systemName: quota.symbolName)
                            .foregroundStyle(quotaColor(quota))
                            .help(quota.detailText())
                            .accessibilityLabel(quota.statusText())
                    }
                    TextField(modelPlaceholder, text: $model)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Model")
                        .focused($focusedField, equals: .model)
                    Button { showingModelPicker = true } label: {
                        Label("Browse…", systemImage: "list.bullet")
                    }
                    .controlSize(.small)
                    .disabled(visibleModels.isEmpty)
                    .help(visibleModels.isEmpty ? "Load models from the provider first" : "Search the \(visibleModels.count) models loaded from \(provider.rawValue)")
                    .popover(isPresented: $showingModelPicker, arrowEdge: .bottom) { modelPickerPopover }
                }
                modelStatusRow
                freeFilterRow
                freeRouterRow
            }
        }
    }

    private var modelPlaceholder: String {
        if loadingModels && models.isEmpty { return "Loading models…" }
        return provider == .custom ? "Model ID (e.g. llama3.2)" : "Choose or type a model ID"
    }

    private var modelStatusRow: some View {
        HStack(alignment: .top, spacing: 6) {
            if loadingModels {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: modelStatusIcon)
                    .foregroundStyle(modelStatusIconColor)
                    .font(.system(size: 11 * appFontScale, weight: .semibold))
                    .frame(width: 14, height: 14)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(modelStatusText)
                    .appFont(.caption)
                    .foregroundStyle(modelsError != nil ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !models.isEmpty {
                    if visibleModels.isEmpty {
                        Text(freeFilterActive ? "No free models are currently listed by \(provider.rawValue)." : "No models match the current filter.")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !trimmedModelInput.isEmpty, !visibleModels.contains(where: { $0.id == trimmedModelInput }) {
                        Text("Not in the loaded list — choose a loaded model or press Load Models.")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if let note = modelSelectionNote {
                        Text(note)
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let quota = selectedQuota, !trimmedModelInput.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: quota.symbolName)
                            .foregroundStyle(quotaColor(quota))
                        Text("\(quota.statusText()). \(quota.reason) The agent switches to the next free model or fallback provider.")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 4)
            Button { loadModels(settings: currentSettings, token: trimmedKey, current: model) } label: {
                Label(loadingModels ? "Loading…" : "Load Models", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
            .disabled(loadingModels || testing)
            .help("Fetch the current model list from \(provider.rawValue)")
        }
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
        if loadingModels { return "Loading models from \(provider.rawValue)…" }
        if let modelsError {
            return modelsError.lowercased().hasPrefix("could not load models") ? modelsError : "Could not load models: \(modelsError)"
        }
        if models.isEmpty {
            if provider.requiresKey && trimmedKey.isEmpty {
                return "Enter an API key and press Load Models to load the provider's model list."
            }
            return "No models loaded yet — press Load Models."
        }
        let isCustom = provider == .custom
        let exhausted = exhaustedVisibleCount
        let exhaustedNote = exhausted > 0 ? " · \(exhausted) with no free tokens" : ""
        if freeFilterActive {
            return "Loaded \(models.count) \(isCustom ? "models" : "coding models") from \(provider.rawValue) · \(visibleModels.count) free\(exhaustedNote)."
        }
        return "Loaded \(models.count) \(isCustom ? "models" : "coding models") from \(provider.rawValue)\(exhaustedNote)."
    }

    private func quotaEntry(provider: AIProviderKind, model: String, isFree: Bool?) -> QuotaExhaustion? {
        _ = quotaRevision
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return FreeQuotaStore.exhaustion(provider: provider, model: model, isFree: isFree)
    }

    private var exhaustedVisibleCount: Int {
        visibleModels.filter { quotaEntry(provider: provider, model: $0.id, isFree: $0.isFree) != nil }.count
    }

    private func quotaColor(_ quota: QuotaExhaustion) -> Color {
        switch quota.kind {
        case .tokensExhausted: return .orange
        case .rateLimited, .timeout: return .secondary
        case .modelUnavailable: return .red
        }
    }

    private var selectedQuota: QuotaExhaustion? {
        guard !trimmedModelInput.isEmpty else { return nil }
        let known = models.first(where: { $0.id == trimmedModelInput })?.isFree
        let freeHint: Bool?
        if let known {
            freeHint = known
        } else if provider == .openRouter {
            freeHint = trimmedModelInput.lowercased().contains(":free")
        } else {
            freeHint = provider.supportsFreeTierFallback ? nil : false
        }
        return quotaEntry(provider: provider, model: trimmedModelInput, isFree: freeHint)
    }

    private var providerPoolQuota: QuotaExhaustion? {
        _ = quotaRevision
        return FreeQuotaStore.providerExhaustion(provider: provider)
    }

    private var fallbackProviderNames: [String] {
        AIProviderKind.allCases.filter { kind in
            guard kind != provider, kind != .custom, kind.supportsFreeTierFallback else { return false }
            let key = (AITokenStore.read(account: kind.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return !key.isEmpty
        }.map(\.rawValue)
    }

    private var freeFilterSupported: Bool {
        provider == .custom || models.contains(where: { $0.isFree != nil })
    }

    private var freeFilterActive: Bool {
        provider != .custom
    }

    private var visibleModels: [ProviderModel] {
        provider == .custom ? models : models.filter { $0.isFree == true }
    }

    private var freeFilterRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "leaf.fill").foregroundStyle(.green).appFont(.caption2)
                Text("Free models only").appFont(.caption, weight: .semibold)
            }
            Text(provider == .custom ? "Custom endpoints may be local/free; paid providers and models are managed separately in Paid Models." : "AI Settings lists only free models from the FreeLLMAPI free catalog or the provider's free pricing/flags. Paid providers and models are configured separately in Open Paid Models… and always require approval before use.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var freeModelsForRouter: [ProviderModel] {
        if provider == .custom { return models }
        if let catalogIDs = FreeLLMCatalogStore.freeModelIDs(for: provider) {
            return models.filter { catalogIDs.contains($0.id) }
        }
        if freeFilterSupported {
            return models.filter { $0.isFree == true }
        }
        // Providers without per-model pricing/free metadata still expose a
        // free-tier catalog; let users pick any loaded model for the router.
        if provider.supportsRouterWithoutPricing {
            return models
        }
        return []
    }

    private var addableRouterModels: [ProviderModel] {
        let existing = Set(routerModels)
        return freeModelsForRouter.filter { !existing.contains($0.id) }
    }

    private var routerHasUnlisted: Bool {
        routerModels.contains { id in !freeModelsForRouter.contains { $0.id == id } }
    }

    private var freeRouterRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Free-first smart router").appFont(.caption, weight: .semibold)
                    Text("Auto-rank free models across all connected providers, then your paid tiers.")
                        .appFont(.caption2).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button { showingFreeRouter = true } label: {
                    Label("Open Free Router…", systemImage: "bolt.horizontal.circle")
                }
                .controlSize(.small)
                .help("Open the complete Free Router view: free-first pool, ranked free models, monthly usage, provider connections and ordered paid tiers")
                Button { showingProviderKeys = true } label: {
                    Label("All providers & API keys…", systemImage: "key.horizontal")
                }
                .controlSize(.small)
                .help("Open the complete list of all providers with secure fields to enter or replace API keys")
            }
            .padding(8)
            .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.accentColor.opacity(0.18)))

            Toggle("Auto-switch through free models on failure", isOn: $autoSwitchFreeModels)
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: autoSwitchFreeModels) { _, newValue in
                    FreeModelRouterStore.setEnabled(newValue)
                }
                .help("When a free model runs out of tokens, is rate-limited, unavailable or returns unusable output, retry with the next free model in the router list")

            Toggle("Switch to another provider when this provider has no free tokens left", isOn: $crossProviderFreeModels)
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: crossProviderFreeModels) { _, newValue in
                    FreeModelRouterStore.setCrossProviderEnabled(newValue)
                }
                .help("Use free models from other free-tier providers that have a saved API key and free quota left")
            Text(crossProviderCaption)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Menu {
                    if freeModelsForRouter.isEmpty {
                        Button(freeFilterSupported ? "No loaded free models available" : "No loaded models available") {}.disabled(true)
                    } else if addableRouterModels.isEmpty {
                        Button(freeFilterSupported ? "All loaded free models are in the router" : "All loaded models are in the router") {}.disabled(true)
                    } else {
                        ForEach(addableRouterModels) { item in
                            Button { addRouterModel(item.id) } label: {
                                Label(item.id, systemImage: quotaEntry(provider: provider, model: item.id, isFree: item.isFree)?.symbolName ?? "plus.circle")
                            }
                        }
                    }
                    Divider()
                    Button(freeFilterSupported ? "Add all loaded free models" : "Add all loaded models") { addAllFreeModels() }
                        .disabled(freeModelsForRouter.isEmpty || addableRouterModels.isEmpty)
                } label: {
                    Label("Add free model…", systemImage: "plus")
                }
                .controlSize(.small)
                .disabled(freeModelsForRouter.isEmpty)
                if !routerModels.isEmpty {
                    Button("Clear") { clearRouterModels() }.controlSize(.small)
                }
                if FreeQuotaStore.hasActiveEntries() {
                    Button("Reset quota marks") {
                        FreeQuotaStore.resetAll()
                        quotaRevision += 1
                    }
                    .controlSize(.small)
                    .help("Clear all no-free-tokens icons and retry those models immediately")
                }
                Spacer(minLength: 4)
                Text("\(routerModels.count) in router")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }

            if routerModels.isEmpty {
                Text(routerEmptyCaption)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(Array(routerModels.enumerated()), id: \.offset) { index, id in
                            routerModelRow(index: index, id: id)
                        }
                    }
                    .padding(.vertical, 1)
                }
                .frame(height: min(CGFloat(routerModels.count) * 27 + 4, 150))
                Text(routerCaption)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var crossProviderCaption: String {
        if !crossProviderFreeModels {
            return "Cross-provider fallback is off — only the current provider's free models are tried."
        }
        if fallbackProviderNames.isEmpty {
            return "No other free-tier provider has a saved API key yet. Add one (for example Google Gemini, Groq or Cerebras) to fall back when \(provider.rawValue) runs out of free tokens."
        }
        return "Fallback providers with saved keys, tried after \(provider.rawValue): \(fallbackProviderNames.joined(separator: ", "))."
    }

    private var routerEmptyCaption: String {
        if loadingModels || models.isEmpty {
            return "Load models to configure which free models the router may switch between."
        }
        if provider.catalogModelsAreFree {
            return "All \(freeModelsForRouter.count) \(provider.rawValue) models count as free models. Add free models to build the auto-switch order — or leave the list empty and the router discovers free candidates automatically; auto-switch through free models on failure is available."
        }
        if provider.supportsRouterWithoutPricing {
            return "\(provider.rawValue) does not publish per-model free pricing, so Free models only is unavailable — you can still add its loaded models to the router below. The router switches through them in order and the cross-provider free sweep includes \(provider.rawValue) when it has a saved key."
        }
        if !freeFilterSupported {
            return "\(provider.rawValue) does not publish per-model free pricing, so same-provider routing is unavailable. Cross-provider fallback can still try free models from other providers with saved keys."
        }
        return "Add free models to the router. The selected model is tried first; when it runs out of free tokens the agent switches through these models in order, then to another provider with free tokens."
    }

    private var routerCaption: String {
        if !autoSwitchFreeModels {
            return "Router is off — turn it on to switch models automatically when a request fails."
        }
        if routerHasUnlisted {
            return "In order after the selected model. A question-mark icon after a name means it is not in the current free list and is skipped when live verification succeeds. The warning triangle before a name means no free tokens are left until its reset time."
        }
        return "In order after the selected model. On a quota, rate-limit, server or unusable-output failure the agent moves to the next free model or fallback provider. The warning triangle before a name means no free tokens are left until its reset time."
    }

    private func routerModelRow(index: Int, id: String) -> some View {
        let listed = freeModelsForRouter.contains(where: { $0.id == id })
        let quota = quotaEntry(provider: provider, model: id, isFree: listed ? true : nil)
        return HStack(spacing: 6) {
            Text("\(index + 1).")
                .appFont(.caption, monospacedDigit: true)
                .foregroundStyle(.secondary)
                .frame(width: 20, alignment: .trailing)
            if let quota {
                Image(systemName: quota.symbolName)
                    .appFont(.caption)
                    .foregroundStyle(quotaColor(quota))
                    .help(quota.detailText())
                    .accessibilityLabel(quota.statusText())
            }
            Text(id)
                .font(.system(size: 11 * appFontScale, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(id)
            if !listed {
                Image(systemName: "questionmark.circle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .help("Not in the provider's currently listed free models — the router will skip it unless live verification is unavailable.")
            }
            Spacer(minLength: 4)
            Button { moveRouterModel(at: index, by: -1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(index == 0)
                .help("Move up")
                .accessibilityLabel("Move \(id) up")
            Button { moveRouterModel(at: index, by: 1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(index == routerModels.count - 1)
                .help("Move down")
                .accessibilityLabel("Move \(id) down")
            Button { removeRouterModel(at: index) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Remove from router")
                .accessibilityLabel("Remove \(id) from router")
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
    }

    private func addRouterModel(_ id: String) {
        guard !routerModels.contains(id) else { return }
        routerModels.append(id)
        FreeModelRouterStore.saveRoutes(routerModels, for: provider)
    }

    private func addAllFreeModels() {
        var seen = Set(routerModels)
        for item in freeModelsForRouter where seen.insert(item.id).inserted {
            routerModels.append(item.id)
        }
        FreeModelRouterStore.saveRoutes(routerModels, for: provider)
    }

    private func clearRouterModels() {
        routerModels = []
        FreeModelRouterStore.saveRoutes([], for: provider)
    }

    private func moveRouterModel(at index: Int, by offset: Int) {
        let target = index + offset
        guard routerModels.indices.contains(index), routerModels.indices.contains(target) else { return }
        routerModels.swapAt(index, target)
        FreeModelRouterStore.saveRoutes(routerModels, for: provider)
    }

    private func removeRouterModel(at index: Int) {
        guard routerModels.indices.contains(index) else { return }
        routerModels.remove(at: index)
        FreeModelRouterStore.saveRoutes(routerModels, for: provider)
    }

    private func freeFilterChanged() {
        UserDefaults.standard.set(freeModelsOnly, forKey: Self.freeModelsKey)
        modelSelectionNote = nil
        guard !models.isEmpty, freeFilterSupported else { return }
        let pool = visibleModels
        guard !pool.isEmpty else {
            modelSelectionNote = "No free models are currently listed by \(provider.rawValue). Turn off Free models only or reload later."
            return
        }
        if !pool.contains(where: { $0.id == trimmedModelInput }),
           let chosen = ModelCatalog.preferredModel(for: provider, from: pool, current: trimmedModelInput) {
            model = chosen
            if freeModelsOnly {
                modelSelectionNote = "Free models only — selected \(chosen) from \(provider.rawValue)'s free models."
            }
        }
    }

    private var freeFilterCaption: String {
        if loadingModels || models.isEmpty {
            return "Show only free models when the provider publishes per-model pricing or free flags (for example OpenRouter)."
        }
        if provider.catalogModelsAreFree {
            if freeModelsOnly {
                return "Showing \(visibleModels.count) free models from \(provider.rawValue)'s free developer catalog."
            }
            return "\(provider.rawValue)'s catalog is a free developer tier — all \(models.count) listed models count as free models for Free models only and automatic switching."
        }
        if !freeFilterSupported {
            if provider.supportsRouterWithoutPricing {
                return "\(provider.rawValue) does not publish per-model free pricing; Free models only is unavailable, showing all \(models.count) models. You can still add them to the router below."
            }
            return "\(provider.rawValue) does not publish per-model free pricing; showing all \(models.count) models."
        }
        if freeModelsOnly {
            if visibleModels.isEmpty { return "No free models are currently listed by \(provider.rawValue)." }
            return "Showing \(visibleModels.count) free model\(visibleModels.count == 1 ? "" : "s") of \(models.count) from \(provider.rawValue)."
        }
        let freeCount = models.filter { $0.isFree == true }.count
        return "Show only models priced at $0 by \(provider.rawValue) (\(freeCount) available)."
    }

    private var filteredModels: [ProviderModel] {
        let query = modelSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let byCategory = modelCategoryFilter == nil ? visibleModels : visibleModels.filter { $0.category == modelCategoryFilter }
        guard !query.isEmpty else { return byCategory }
        return byCategory.filter { $0.searchText.contains(query) }
    }

    private var modelPickerPopover: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search \(visibleModels.count) free models", text: $modelSearch)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13 * appFontScale))
                    .accessibilityLabel("Search models")
                if !modelSearch.isEmpty {
                    Button("Clear") { modelSearch = "" }.controlSize(.small)
                }
            }
            Picker("Model type", selection: $modelCategoryFilter) {
                Text("All types").tag(ModelCategory?.none)
                ForEach(ModelCategory.allCases, id: \.self) { category in
                    Text(category.rawValue).tag(ModelCategory?.some(category))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            if filteredModels.isEmpty {
                ContentUnavailableView("No matching models", systemImage: "magnifyingglass", description: Text("Try a different search."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(filteredModels) { item in
                            modelPickerRow(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if exhaustedVisibleCount > 0 {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .appFont(.caption)
                            .foregroundStyle(.orange)
                        Text("Warning icon before a name: no free tokens left until reset — skipped automatically.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                if let selectedQuota {
                    Image(systemName: selectedQuota.symbolName)
                        .foregroundStyle(quotaColor(selectedQuota))
                    Text("\(selectedQuota.statusText()) — skipped until reset.")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .help(selectedQuota.detailText())
                } else {
                    Text("\(filteredModels.count) of \(visibleModels.count) free models")
                        .font(.system(size: 12 * appFontScale))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Refresh") { loadModels(settings: currentSettings, token: trimmedKey, current: model) }
                    .controlSize(.small)
                    .disabled(loadingModels)
                Button("Close") { showingModelPicker = false }
                    .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 440, height: 380)
    }

    private func modelPickerRow(_ item: ProviderModel) -> some View {
        let quota = quotaEntry(provider: provider, model: item.id, isFree: item.isFree)
        return Button { chooseModel(item.id) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: trimmedModelInput == item.id ? "checkmark" : "circle")
                    .appFont(.caption)
                    .foregroundStyle(trimmedModelInput == item.id ? Color.accentColor : Color.secondary)
                    .frame(width: 12)
                if let quota {
                    Image(systemName: quota.symbolName)
                        .appFont(.caption)
                        .foregroundStyle(quotaColor(quota))
                        .help(quota.detailText())
                        .accessibilityLabel(quota.statusText())
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(item.id).font(.system(size: 13 * appFontScale, weight: .medium, design: .monospaced))
                        modelCategoryBadge(item.category)
                    }
                    if let name = item.name, !name.isEmpty, name.caseInsensitiveCompare(item.id) != .orderedSame {
                        Text(name).font(.system(size: 12 * appFontScale)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(trimmedModelInput == item.id ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
    }

    private func chooseModel(_ id: String) {
        model = id
        modelSelectionNote = nil
        showingModelPicker = false
        status = SettingsStatus(message: "Model selected — press Save to store it.", isError: false)
    }

    private func modelCategoryBadge(_ category: ModelCategory) -> some View {
        let color: Color = category == .code ? Color.accentColor : (category == .image ? Color.purple : Color.secondary)
        return Text(category.rawValue.uppercased())
            .font(.system(size: 7.5, weight: .bold))
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
            .help("Model type: \(category.rawValue). Code = coding/text model; Image = image-generation model (not used for coding); Other = general text/chat/vision model.")
    }

    private var freeProviderChoices: [AIProviderKind] {
        AIProviderKind.allCases.filter { $0.supportsFreeTierFallback || $0 == .custom }
    }

    private var paidModelsRedirectPanel: some View {
        panel("Paid providers & models", icon: "creditcard") {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "lock.shield.fill").foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Managed separately from AI Settings").appFont(.caption, weight: .semibold)
                    Text("AI Settings only configures free providers and free models. Paid providers and models live in their own view, and every paid model always requires your approval before it is used.")
                        .appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { showingPaidModels = true } label: {
                    Label("Open Paid Models…", systemImage: "creditcard")
                }
                .controlSize(.small)
                .help("Open the separate Paid Providers & Models view to configure ordered paid tiers and approval behavior")
            }
            .padding(9)
            .background(Color.orange.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.orange.opacity(0.18)))
        }
    }

    private var helperProviderChoices: [AIProviderKind] {
        freeProviderChoices.filter { kind in
            if kind == .custom { return true }
            if helperProvider == kind { return true }
            if AITokenStore.hasToken(account: kind.rawValue) { return true }
            if kind == provider && !trimmedKey.isEmpty { return true }
            return false
        }
    }

    private var helperProviderBinding: Binding<AIProviderKind?> {
        Binding(get: { helperProvider }, set: { newValue in
            helperProvider = newValue
            helperModelID = ""
            helperModels = []
            helperModelsError = nil
            helperLoadingModels = false
            guard let newValue else {
                helperBaseURL = ""
                return
            }
            helperBaseURL = newValue == provider ? baseURL.trimmingCharacters(in: .whitespacesAndNewlines) : newValue.defaultBaseURL
            loadHelperModels(for: newValue)
        })
    }

    private func helperKey(for kind: AIProviderKind) -> String {
        let stored = (AITokenStore.read(account: kind.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == provider, !trimmedKey.isEmpty { return trimmedKey }
        return stored
    }

    private func helperQuota(for modelID: String) -> QuotaExhaustion? {
        _ = quotaRevision
        guard let hp = helperProvider, !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let freeHint = helperModels.first(where: { $0.id == modelID })?.isFree
        return quotaEntry(provider: hp, model: modelID, isFree: freeHint)
    }

    private var helperModelPanel: some View {
        panel("Fast Helper Model (optional)", icon: "bolt.fill") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Optional lightweight FREE model for the initial <plan> outline and targeted swiftc -parse syntax repair turns. Only free helper models from free providers are allowed; paid helper models are never used automatically. Multi-file SwiftUI code generation stays on the free primary model and free-model router. If the helper fails, is out of quota or has no saved key, the agent falls back to the primary free model automatically. API keys stay in the protected token file.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Use helper for small Edit with AI changes", isOn: $routeSmallEditsToHelper)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(helperProvider == nil)
                    .help("Route short, localized Edit with AI requests (under ~180 characters with no new screen, database, SwiftData or navigation keywords — for example a text, color, copy or single-view tweak) to the helper model. Full app generation and complex multi-file edits stay on the primary model / router.")
                HStack(spacing: 8) {
                    Picker("Fast Helper provider", selection: helperProviderBinding) {
                        Text("Off").tag(AIProviderKind?.none)
                        ForEach(helperProviderChoices) { kind in
                            Text(kind.rawValue).tag(Optional(kind))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 190)
                    .accessibilityLabel("Fast Helper provider")
                    .help("Choose a provider that has a saved API key (or the keyless Custom endpoint). Only <plan> outlines and swiftc -parse syntax repairs use this model.")
                    TextField("Helper model ID (e.g. a fast free coding model)", text: $helperModelID)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .disabled(helperProvider == nil)
                        .accessibilityLabel("Fast Helper model")
                        .help("The lightweight model that handles <plan> outlines and swiftc -parse syntax repairs. Load models from the helper provider or type an exact model ID.")
                    if let hp = helperProvider {
                        Button { loadHelperModels(for: hp) } label: {
                            Label(helperLoadingModels ? "Loading…" : "Load models", systemImage: "arrow.clockwise")
                        }
                        .controlSize(.small)
                        .disabled(helperLoadingModels)
                        .help("Fetch the live coding model list from \(hp.rawValue)")
                        Menu {
                            if helperModels.isEmpty {
                                Button("No loaded helper models") {}.disabled(true)
                            } else {
                                ForEach(helperModels) { item in
                                    Button {
                                        helperModelID = item.id
                                    } label: {
                                        Label("\(item.id) · \(item.category.rawValue)", systemImage: quotaEntry(provider: hp, model: item.id, isFree: item.isFree)?.symbolName ?? item.category.symbolName)
                                    }
                                }
                            }
                        } label: {
                            Label("Choose loaded…", systemImage: "list.bullet")
                        }
                        .controlSize(.small)
                        .disabled(helperModels.isEmpty)
                        .help("Choose from the live loaded coding models for the helper provider")
                        Button("Clear") { clearHelperModel() }
                            .controlSize(.small)
                            .help("Turn the Fast Helper Model off. Press Save to store the change.")
                    }
                    Spacer(minLength: 0)
                }
                if helperProvider == .custom {
                    TextField("Helper base URL (OpenAI-compatible endpoint)", text: $helperBaseURL)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Fast Helper base URL")
                        .help("Base URL for the custom helper endpoint; it may be keyless, for example http://localhost:11434/v1.")
                }
                if let hp = helperProvider {
                    HStack(alignment: .top, spacing: 6) {
                        if let quota = helperQuota(for: helperModelID) {
                            Image(systemName: quota.symbolName)
                                .foregroundStyle(quotaColor(quota))
                                .help(quota.detailText())
                        }
                        if helperLoadingModels {
                            ProgressView().controlSize(.small)
                            Text("Loading helper models from \(hp.rawValue)…")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                        } else if let error = helperModelsError {
                            Text(error)
                                .appFont(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if helperKey(for: hp).isEmpty && hp.requiresKey {
                            Text("No API key saved for \(hp.rawValue). Switch the primary Provider above to \(hp.rawValue), save its key, then choose it here.")
                                .appFont(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if !helperModels.isEmpty {
                            Text("\(helperModels.count) coding model\(helperModels.count == 1 ? "" : "s") loaded from \(hp.rawValue)." + (helperQuota(for: helperModelID) != nil ? " The selected helper has no free tokens left and will be skipped automatically." : ""))
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Load models to choose a helper model from \(hp.rawValue), or type its model ID. The helper only runs <plan> and swiftc -parse repairs; generation stays on the primary model.")
                                .appFont(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private func loadHelperModels(for kind: AIProviderKind) {
        helperLoadingModels = true
        helperModelsError = nil
        helperModels = []
        let key = helperKey(for: kind)
        if kind.requiresKey && key.isEmpty {
            helperLoadingModels = false
            helperModelsError = "No API key saved for \(kind.rawValue). Save its key first, then load helper models."
            return
        }
        let explicit = helperBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = explicit.isEmpty ? (kind == provider ? baseURL.trimmingCharacters(in: .whitespacesAndNewlines) : kind.defaultBaseURL) : explicit
        let requestID = UUID()
        helperModelLoadID = requestID
        Task {
            do {
                _ = try? await FreeLLMCatalogStore.refreshIfNeeded()
                let fetched = try await ModelCatalog.fetchModels(settings: AISettings(provider: kind, baseURL: base, model: ""), token: key)
                guard helperModelLoadID == requestID else { return }
                let freeOnly = kind == .custom ? fetched : fetched.filter { $0.isFree == true }
                helperModels = freeOnly
                helperLoadingModels = false
                if freeOnly.isEmpty {
                    helperModelsError = "\(kind.rawValue) returned no free coding models — paid helper models are not used automatically."
                }
            } catch {
                guard helperModelLoadID == requestID else { return }
                helperModels = []
                helperLoadingModels = false
                helperModelsError = "Could not load helper models from \(kind.rawValue): \(error.localizedDescription)"
            }
        }
    }

    private func clearHelperModel() {
        helperProvider = nil
        helperModelID = ""
        helperBaseURL = ""
        helperModels = []
        helperModelsError = nil
        helperLoadingModels = false
        routeSmallEditsToHelper = true
        status = SettingsStatus(message: "Fast Helper Model cleared — press Save to store the change.", isError: false)
    }

    private var paidTiersPanel: some View {
        panel("Paid tiers", icon: "creditcard") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Free models and other providers with free tiers (including Google Gemini when its API key is saved) are always checked first. Only when all free tiers are out of tokens does iOS Build Assistant ask before using a paid tier. Add one or more paid provider/model tiers below; the paid-tier picker offers them in this order. API keys stay in the protected token file.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if paidTiers.isEmpty {
                    Text("No paid tiers selected yet. Without configured tiers, paid models are detected automatically from providers with saved API keys as a fallback.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(Array(paidTiers.enumerated()), id: \.element.id) { index, tier in
                                paidTierRow(index: index, tier: tier)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .frame(height: min(CGFloat(paidTiers.count) * 30 + 4, 150))
                }
                Divider()
                fieldLabel("Add paid tier")
                HStack(spacing: 6) {
                    Picker("Paid provider", selection: $newPaidProvider) {
                        ForEach(AIProviderKind.allCases.filter { $0 != .custom }) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 185)
                    .accessibilityLabel("Paid tier provider")
                    .onChange(of: newPaidProvider) { _, _ in
                        newPaidModel = ""
                        paidTierModels = []
                        paidTierModelsError = nil
                    }
                    TextField("Model ID (e.g. gemini-2.5-pro)", text: $newPaidModel)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .accessibilityLabel("Paid tier model")
                    Button { loadPaidModels(for: newPaidProvider) } label: {
                        Label(paidTierLoadingModels ? "Loading…" : "Load models", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .disabled(paidTierLoadingModels)
                    .help("Load models from \(newPaidProvider.rawValue) using its saved API key")
                    Button("Add") { addPaidTier() }
                        .controlSize(.small)
                        .disabled(newPaidModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || paidTierLoadingModels)
                }
                if !paidTierModels.isEmpty {
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(paidTierModels) { item in
                                Button(item.id) { newPaidModel = item.id }
                            }
                        } label: {
                            Label("Choose a loaded model…", systemImage: "list.bullet")
                        }
                        .controlSize(.small)
                        Text("\(paidTierModels.count) loaded from \(newPaidProvider.rawValue)")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let paidTierModelsError {
                    Label(paidTierModelsError, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if paidTierKeyMissing(for: newPaidProvider) {
                    Label("No API key is saved for \(newPaidProvider.rawValue) yet. Switch Provider above to \(newPaidProvider.rawValue), save its key in API Key, then add it here.", systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Uses the saved API key for \(newPaidProvider.rawValue); the token is never stored in the paid tier list.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func paidTierRow(index: Int, tier: PaidTierConfig) -> some View {
        HStack(spacing: 6) {
            Text("\(index + 1).")
                .appFont(.caption, monospacedDigit: true)
                .foregroundStyle(.secondary)
                .frame(width: 20, alignment: .trailing)
            if paidTierKeyMissing(for: tier.provider) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .help("No saved API key for \(tier.provider.rawValue) — this tier is skipped until its key is saved.")
            }
            Text(tier.label)
                .font(.system(size: 11 * appFontScale, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .help(tier.label)
            Spacer(minLength: 4)
            Button { movePaidTier(from: index, to: index - 1) } label: { Image(systemName: "arrow.up") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(index == 0)
                .help("Move up (tried earlier)")
                .accessibilityLabel("Move \(tier.label) up")
            Button { movePaidTier(from: index, to: index + 1) } label: { Image(systemName: "arrow.down") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .disabled(index == paidTiers.count - 1)
                .help("Move down")
                .accessibilityLabel("Move \(tier.label) down")
            Button { removePaidTier(tier) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Remove paid tier")
                .accessibilityLabel("Remove \(tier.label) from paid tiers")
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 6)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
    }

    private func paidTierKeyMissing(for provider: AIProviderKind) -> Bool {
        guard provider.requiresKey else { return false }
        let stored = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !stored.isEmpty { return false }
        return !(provider == self.provider && !trimmedKey.isEmpty)
    }

    private func loadPaidModels(for provider: AIProviderKind) {
        let stored = (AITokenStore.read(account: provider.rawValue) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let key = (provider == self.provider && !trimmedKey.isEmpty) ? trimmedKey : stored
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURLForProvider = (provider == self.provider && !trimmedBase.isEmpty) ? trimmedBase : provider.defaultBaseURL
        paidTierLoadingModels = true
        paidTierModelsError = nil
        paidTierModels = []
        if provider.requiresKey && key.isEmpty {
            paidTierLoadingModels = false
            paidTierModelsError = "Save an API key for \(provider.rawValue) first, then load its models."
            return
        }
        let requestID = UUID()
        paidTierModelLoadID = requestID
        Task {
            do {
                let fetched = try await ModelCatalog.fetchModels(settings: AISettings(provider: provider, baseURL: baseURLForProvider, model: ""), token: key)
                guard paidTierModelLoadID == requestID else { return }
                let paid = fetched.filter { $0.isFree != true }
                paidTierModels = paid
                paidTierLoadingModels = false
                if paid.isEmpty {
                    paidTierModelsError = "\(provider.rawValue) did not list any paid models. You can still type a model ID."
                }
            } catch {
                guard paidTierModelLoadID == requestID else { return }
                paidTierModels = []
                paidTierLoadingModels = false
                paidTierModelsError = "Could not load models from \(provider.rawValue): \(error.localizedDescription)"
            }
        }
    }

    private func addPaidTier() {
        let modelID = newPaidModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelID.isEmpty else {
            status = SettingsStatus(message: "Enter a model ID for the paid tier.", isError: true)
            return
        }
        guard let added = PaidTierStore.add(provider: newPaidProvider, model: modelID) else {
            status = SettingsStatus(message: "\(newPaidProvider.rawValue) · \(modelID) is already in your paid tiers or is not supported.", isError: true)
            return
        }
        paidTiers = PaidTierStore.load()
        newPaidModel = ""
        if paidTierKeyMissing(for: added.provider) {
            status = SettingsStatus(message: "Paid tier added — save an API key for \(added.provider.rawValue) to use it.", isError: false)
        } else {
            status = SettingsStatus(message: "Paid tier added — \(added.label).", isError: false)
        }
    }

    private func removePaidTier(_ tier: PaidTierConfig) {
        PaidTierStore.remove(id: tier.id)
        paidTiers = PaidTierStore.load()
        status = SettingsStatus(message: "Removed paid tier \(tier.label).", isError: false)
    }

    private func movePaidTier(from index: Int, to target: Int) {
        PaidTierStore.move(from: index, to: target)
        paidTiers = PaidTierStore.load()
    }

    private var agentMemoryPanel: some View {
        panel("Agent memory", icon: "brain.head.profile") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Notes and project preferences are injected into every Create with AI prompt. Recent successful apps are remembered as short summaries so later runs can reuse architecture and convention hints — full source files are not stored here. Memory never contains API tokens.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                fieldLabel("Preferences & project notes")
                TextEditor(text: $agentMemoryNotes)
                    .font(.system(size: 12 * appFontScale))
                    .frame(minHeight: 112)
                    .padding(5)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.09)))
                    .onChange(of: agentMemoryNotes) { _, newValue in
                        AgentMemoryStore.notes = newValue
                    }
                Text("For example: “Prefer compact cards with system materials. Use @Observable stores and NavigationStack. Keep files under ~150 lines.”")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                HStack(spacing: 8) {
                    Text("Recent remembered apps").appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text("\(agentMemoryRuns.count) remembered").appFont(.caption).foregroundStyle(.secondary)
                    Button("Refresh") {
                        agentMemoryRuns = AgentMemoryStore().load()
                    }
                    .controlSize(.small)
                    Button("Clear memory") {
                        AgentMemoryStore().clear()
                        agentMemoryRuns = []
                        status = SettingsStatus(message: "Agent memory of recent apps cleared.", isError: false)
                    }
                    .controlSize(.small)
                    .disabled(agentMemoryRuns.isEmpty)
                }
                if agentMemoryRuns.isEmpty {
                    Text("No remembered apps yet. A summary is added after a successful Create with AI.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(agentMemoryRuns.prefix(5)) { entry in
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(entry.appName) · \(entry.provider) · \(entry.model)")
                                    .appFont(.caption, weight: .semibold)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(entry.promptSummary)
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(entry.files.joined(separator: ", "))
                                    .font(.system(size: 10 * appFontScale, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
            }
        }
    }

    private var keyPanel: some View {
        panel("API Key", icon: "key") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Group {
                        if showKey {
                            TextField(provider.keyPlaceholder, text: $apiKey)
                        } else {
                            SecureField(provider.keyPlaceholder, text: $apiKey)
                        }
                    }
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("API key")
                        .focused($focusedField, equals: .key)
                    Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }
                        .buttonStyle(.borderless)
                        .help(showKey ? "Hide API key" : "Show API key")
                        .accessibilityLabel(showKey ? "Hide API key" : "Show API key")
                    Button("Paste") { pasteKey() }
                        .controlSize(.small)
                    if !apiKey.isEmpty || storedKeyFingerprint != nil {
                        Button("Clear") { clearKey() }
                            .controlSize(.small)
                    }
                }
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: statusIconName)
                        .foregroundStyle(statusColor)
                    Text(keyStatus)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if showsTestButton {
                        Button { testConnection() } label: {
                            HStack(spacing: 5) {
                                if testing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "bolt.fill")
                                }
                                Text(testing ? "Testing…" : testButtonTitle)
                            }
                        }
                        .controlSize(.small)
                        .disabled(!canTest)
                        .help("Send a tiny request to verify the provider, model and token")
                    }
                }
                Text("Stored in a protected file (owner-only 0600) in Application Support, never in project files, logs or UserDefaults. The key is sent only to your selected provider.")
                    .help(AITokenStore.fileURL.path)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var agentNote: some View {
        panel("How the coding agent works", icon: "wand.and.stars") {
            VStack(alignment: .leading, spacing: 7) {
                bullet("Enter an idea in New iOS Project and press Create with AI. Empty prompts still create the plain starter.")
                bullet("Your prompt, project details and model are sent directly to \(provider.rawValue) with your key; files come back as modern iOS 18 SwiftUI.")
                bullet("The agent writes App/ContentView.swift plus Models/, Views/, Components/ and Store/ files. Paths are validated, then XcodeGen creates the project and shared scheme.")
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            footerStatus
            Spacer(minLength: 12)
            Button("Close") { AppWindows.closeWindow("settings") }
                .keyboardShortcut(.cancelAction)
            if selectedTab == .ai {
                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(testing)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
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
                Image(systemName: selectedTab == .app || selectedTab == .skills ? "checkmark.circle" : "lock.shield").foregroundStyle(.secondary)
                Text(footerHint).appFont(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var footerHint: String {
        switch selectedTab {
        case .app: return "Changes apply immediately."
        case .skills: return "Skills are saved immediately and injected into Create with AI."
        case .ai: return "Free provider, free model and key are stored on Save. Paid models live on their own card."
        case .mcp: return "Tokens stay in a protected file."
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
        let storedSettings = AISettingsStore.load()
        let settings: AISettings
        if freeProviderChoices.contains(storedSettings.provider) {
            settings = storedSettings
        } else {
            // AI Settings is free-only now: migrate a saved paid primary provider
            // to a free provider that has a saved key, or Google Gemini.
            let accounts = AITokenStore.accountsWithTokens()
            let freeWithKey = freeProviderChoices.first { $0 != .custom && $0.supportsFreeTierFallback && accounts.contains($0.rawValue) }
            let migrated = freeWithKey ?? .google
            settings = AISettings(provider: migrated, baseURL: migrated.defaultBaseURL, model: "")
        }
        provider = settings.provider
        baseURL = settings.baseURL
        model = settings.model
        freeModelsOnly = true
        aiPaidTiers = PaidTierStore.load()
        appearanceMode = AppearanceStore.load()
        developerName = DeveloperIdentityStore().loadName()
        developerLogoPNG = DeveloperIdentityStore().loadLogoPNG()
        let key = AITokenStore.read(account: settings.provider.rawValue) ?? ""
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        autoSwitchFreeModels = FreeModelRouterStore.isEnabled
        crossProviderFreeModels = FreeModelRouterStore.crossProviderEnabled
        routerModels = FreeModelRouterStore.routes(for: settings.provider)
        paidTiers = PaidTierStore.load()
        helperProvider = settings.helperProvider
        helperModelID = settings.helperModelID ?? ""
        if let helper = settings.helperProvider {
            helperBaseURL = settings.helperBaseURL ?? (helper == settings.provider ? settings.trimmedBaseURL : helper.defaultBaseURL)
        } else {
            helperBaseURL = ""
        }
        routeSmallEditsToHelper = settings.usesHelperForSmallEdits
        helperModels = []
        helperModelsError = nil
        newPaidProvider = settings.provider == .custom ? .openAI : settings.provider
        agentMemoryNotes = AgentMemoryStore.notes
        agentMemoryRuns = AgentMemoryStore().load()
        quotaRevision += 1
        loaded = true
        if selectedTab == .ai {
            loadModels(settings: settings, token: key, current: settings.model)
            if let hp = settings.helperProvider { loadHelperModels(for: hp) }
        }
    }

    private func selectProvider(_ newProvider: AIProviderKind) {
        keyDebounce?.cancel()
        provider = newProvider
        baseURL = newProvider.defaultBaseURL
        model = ""
        showKey = false
        status = nil
        let key = AITokenStore.read(account: newProvider.rawValue) ?? ""
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        routerModels = FreeModelRouterStore.routes(for: newProvider)
        quotaRevision += 1
        let settings = AISettings(provider: newProvider, baseURL: newProvider.defaultBaseURL, model: "")
        loadModels(settings: settings, token: key, current: "")
    }

    private func loadModels(settings override: AISettings? = nil, token overrideToken: String? = nil, current: String? = nil) {
        let settings = override ?? currentSettings
        let requestedProvider = settings.provider
        let key = (overrideToken ?? trimmedKey).trimmingCharacters(in: .whitespacesAndNewlines)
        let desired = (current ?? model).trimmingCharacters(in: .whitespacesAndNewlines)
        let requestID = UUID()
        modelLoadID = requestID
        loadingModels = true
        modelsError = nil
        modelSelectionNote = nil
        models = []
        showingModelPicker = false
        modelSearch = ""
        if requestedProvider.requiresKey && key.isEmpty {
            loadingModels = false
            return
        }
        modelsLoadedOnce = true
        Task {
            do {
                _ = try? await FreeLLMCatalogStore.refreshIfNeeded()
                let fetched = try await ModelCatalog.fetchModels(settings: settings, token: key)
                guard modelLoadID == requestID else { return }
                models = fetched
                loadingModels = false
                if fetched.isEmpty {
                    modelsError = "\(requestedProvider.rawValue) returned no models."
                    return
                }
                let freeSupported = requestedProvider == .custom || fetched.contains(where: { $0.isFree != nil })
                let freeActive = requestedProvider != .custom
                let pool = requestedProvider == .custom ? fetched : fetched.filter { $0.isFree == true }
                if pool.isEmpty {
                    if freeActive { modelSelectionNote = "No free models are currently listed by \(requestedProvider.rawValue). Turn off Free models only or reload later." }
                    return
                }
                let chosen = ModelCatalog.preferredModel(for: requestedProvider, from: pool, current: desired)
                if let chosen { model = chosen }
                if !desired.isEmpty, let chosen, chosen != desired {
                    let offered = fetched.contains(where: { $0.id == desired })
                    if freeActive && offered {
                        modelSelectionNote = "Saved model \(desired) is not free; selected \(chosen) from \(requestedProvider.rawValue)'s free models."
                    } else if !offered {
                        modelSelectionNote = "Saved model \(desired) is not offered by \(requestedProvider.rawValue); selected \(chosen) from the loaded list."
                    }
                }
            } catch {
                guard modelLoadID == requestID else { return }
                models = []
                loadingModels = false
                modelsError = error.localizedDescription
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
        if provider != .custom {
            if let chosen = models.first(where: { $0.id == settings.trimmedModel }), chosen.category == .image {
                status = SettingsStatus(message: "\(settings.trimmedModel) is an Image model, not a coding/text model. Choose a Code or Other model for AI app creation.", isError: true)
                return
            }
            if !provider.modelSupportsChatEndpoint(settings.trimmedModel) {
                status = SettingsStatus(message: "\(settings.trimmedModel) is not a chat model on \(provider.rawValue) — it does not support /chat/completions. Choose a chat or coding model.", isError: true)
                return
            }
            if models.isEmpty {
                if loadingModels {
                    status = SettingsStatus(message: "Loading models from \(provider.rawValue) — wait a moment, then press Save again.", isError: false)
                } else {
                    status = SettingsStatus(message: "Load the model list from \(provider.rawValue) before saving.", isError: true)
                    loadModels(settings: settings, token: key, current: model)
                }
                return
            }
            if !models.isEmpty {
                let available = visibleModels
                if freeFilterActive && available.isEmpty {
                    status = SettingsStatus(message: "No free models are currently listed by \(provider.rawValue). Turn off Free models only or press Load Models.", isError: true)
                    return
                }
                if !available.contains(where: { $0.id == settings.trimmedModel }) {
                    let label = freeFilterActive ? "free models" : "models"
                    status = SettingsStatus(message: "Model \(settings.trimmedModel) is not in the \(available.count) \(label) loaded from \(provider.rawValue). Choose an available model.", isError: true)
                    return
                }
            }
        }
        if let helperIssue = settings.helperValidationError(primaryToken: key) {
            status = SettingsStatus(message: helperIssue, isError: true)
            return
        }
        if let hp = helperProvider {
            if helperLoadingModels {
                status = SettingsStatus(message: "Loading helper models from \(hp.rawValue) — wait a moment, then press Save again.", isError: false)
                return
            }
            if hp != .custom, !helperModels.isEmpty,
               !helperModels.contains(where: { $0.id == settings.trimmedHelperModelID }) {
                status = SettingsStatus(message: "Helper model \(settings.trimmedHelperModelID) is not in the \(helperModels.count) models loaded from \(hp.rawValue). Choose a loaded helper model.", isError: true)
                return
            }
        }
        if key.isEmpty {
            AITokenStore.delete(account: provider.rawValue)
        } else if !AITokenStore.save(key, account: provider.rawValue) {
            status = SettingsStatus(message: "Could not save the API key to the protected token file.", isError: true)
            return
        }
        AISettingsStore.save(settings)
        baseURL = settings.trimmedBaseURL
        model = settings.trimmedModel
        helperModelID = settings.helperProvider == nil ? "" : settings.trimmedHelperModelID
        helperBaseURL = settings.helperProvider == nil ? "" : (settings.helperBaseURL ?? settings.helperProvider?.defaultBaseURL ?? "")
        routeSmallEditsToHelper = settings.usesHelperForSmallEdits
        apiKey = key
        loadedKey = key
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        modelSelectionNote = nil
        quotaRevision += 1
        let helperSummary = settings.helperModel.map { " · helper \($0.provider.rawValue)/\($0.model)" } ?? ""
        status = SettingsStatus(message: "Saved — \(provider.rawValue) · \(settings.trimmedModel)\(helperSummary).", isError: false)
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
    }

    private func testConnection() {
        let settings = currentSettings
        let key = trimmedKey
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
                status = SettingsStatus(message: "Connected — \(provider.rawValue) responded.", isError: false)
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
        AITokenStore.delete(account: provider.rawValue)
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
}
