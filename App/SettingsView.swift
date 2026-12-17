import SwiftUI
import AppKit

extension Notification.Name {
    static let aiSettingsChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.aiSettingsChanged")
}

@MainActor struct SettingsView: View {
    @Environment(\.colorScheme) private var appearance
    @FocusState private var focusedField: Field?
    @State private var provider: AIProviderKind = .openAI
    @State private var baseURL = AIProviderKind.openAI.defaultBaseURL
    @State private var model = AIProviderKind.openAI.defaultModel
    @State private var apiKey = ""
    @State private var loadedKey = ""
    @State private var storedKeyFingerprint: String?
    @State private var showKey = false
    @State private var loaded = false
    @State private var testing = false
    @State private var status: SettingsStatus?
    @State private var appearanceMode = AppearanceStore.load()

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
        AISettings(provider: provider, baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines), model: model.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var trimmedKey: String { apiKey.trimmingCharacters(in: .whitespacesAndNewlines) }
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
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    appearancePanel
                    providerPanel
                    keyPanel
                    agentNote
                }
                .padding(18)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            Divider()
            footer
        }
        .frame(minWidth: 700, minHeight: 540)
        .background(canvas)
        .task { load() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 143/255.0, green: 104/255.0, blue: 240/255.0), Color(red: 67/255.0, green: 126/255.0, blue: 235/255.0)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "sparkles")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Settings").font(.title2.bold())
                Text("Appearance, AI provider and bring-your-own-key controls.").foregroundStyle(.secondary)
            }
            Spacer()
            Label("BYOK", systemImage: "key.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(get: { appearanceMode }, set: { mode in
            appearanceMode = mode
            AppearanceStore.save(mode)
            status = SettingsStatus(message: "Appearance set to \(mode.rawValue).", isError: false)
        })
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
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
    }

    private var providerPanel: some View {
        panel("Provider", icon: "cpu") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Provider")
                Picker("Provider", selection: providerBinding) {
                    ForEach(AIProviderKind.allCases) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .labelsHidden()
                .accessibilityLabel("Provider")

                fieldLabel("Base URL")
                TextField(provider.defaultBaseURL, text: $baseURL)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Base URL")
                    .focused($focusedField, equals: .baseURL)
                Text(provider.baseURLHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                fieldLabel("Model")
                HStack(spacing: 6) {
                    TextField(provider == .custom ? "Model ID (e.g. llama3.2)" : "Model ID", text: $model)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Model")
                        .focused($focusedField, equals: .model)
                    if !provider.suggestedModels.isEmpty {
                        Menu {
                            ForEach(provider.suggestedModels, id: \.self) { id in
                                Button(id) { model = id }
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel("Suggested models")
                        .help("Choose a suggested model")
                    }
                }
                Text(provider == .custom ? "Any OpenAI-compatible endpoint works. Enter the model ID your server expects." : "Pick a suggested model or type any model ID supported by your account.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                        .font(.caption)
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
                    .font(.caption)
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
            Button("Save") { save() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(testing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var footerStatus: some View {
        HStack(spacing: 9) {
            if testing {
                ProgressView().controlSize(.small)
                Text("Testing \(provider.rawValue)…").font(.callout).foregroundStyle(.secondary)
            } else if let status {
                Image(systemName: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(status.isError ? Color.orange : Color.green)
                Text(status.message)
                    .font(.callout)
                    .lineLimit(2)
                    .help(status.message)
            } else {
                Image(systemName: "lock.shield").foregroundStyle(.secondary)
                Text("Tokens stay in a protected file.").font(.callout).foregroundStyle(.secondary)
            }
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
        baseURL = settings.baseURL
        model = settings.model
        appearanceMode = AppearanceStore.load()
        let key = AITokenStore.read(account: settings.provider.rawValue) ?? ""
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        loaded = true
    }

    private func selectProvider(_ newProvider: AIProviderKind) {
        provider = newProvider
        baseURL = newProvider.defaultBaseURL
        model = newProvider.defaultModel
        showKey = false
        status = nil
        let key = AITokenStore.read(account: newProvider.rawValue) ?? ""
        apiKey = key
        loadedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        storedKeyFingerprint = AITokenStore.fingerprint(key)
    }

    private func save() {
        let settings = currentSettings
        let key = trimmedKey
        if let issue = settings.validationError(token: key) {
            status = SettingsStatus(message: issue, isError: true)
            return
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
        apiKey = key
        loadedKey = key
        storedKeyFingerprint = AITokenStore.fingerprint(key)
        status = SettingsStatus(message: "Saved — \(provider.rawValue) · \(settings.trimmedModel).", isError: false)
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
                _ = try await AgentClient().complete(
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
            Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).font(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }
}
