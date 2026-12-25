import SwiftUI
import AppKit

/// Settings → AI card for adding any OpenAI-compatible provider: display
/// name, Base URL and API key, with a Retrieve Models button that calls
/// GET {baseURL}/models. Saved endpoints can be edited, deleted, or activated
/// as the active AI provider for prompts.
struct OpenAICompatibleProvidersView: View {
    var onUse: (OpenAICompatibleProvider) -> Void

    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent

    @State private var providers: [OpenAICompatibleProvider] = []
    @State private var name = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var showKey = false
    @State private var selectedModel = ""
    @State private var models: [ProviderModel] = []
    @State private var modelsFetchedAt: Date?
    @State private var loadingModels = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var editingID: UUID?
    @State private var editingOriginalBase: String?
    @State private var loaded = false

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedBase: String {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    private var baseURLIssue: String? {
        if normalizedBase.isEmpty { return "Enter a Base URL for the OpenAI-compatible endpoint." }
        guard let url = URL(string: normalizedBase),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty else {
            return "Enter a valid http(s) Base URL, for example http://localhost:11434/v1."
        }
        return nil
    }

    private var savedKeyFingerprint: String? {
        let saved = AITokenStore.token(provider: .custom, baseURL: normalizedBase)
        return AITokenStore.fingerprint(saved)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .foregroundStyle(.teal)
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                Text("OpenAI-compatible providers")
                    .font(.system(size: 19 * appFontScale, weight: .bold))
            }
            bodyText("Add any OpenAI-compatible server or gateway here: a display name, the Base URL and its API key. Press Retrieve Models to call GET {Base URL}/models, pick a model, then add the provider and press Use with AI to make it the active choice for prompts. Keys stay in the protected SQLite tokens table, stored per endpoint URL.")
            caption("Works with LM Studio, Ollama, vLLM, LiteLLM, llama.cpp server, Azure-style proxies and hosted OpenAI-compatible gateways. Local servers often work without a key; hosted gateways usually need one. Each endpoint keeps its own key even when the same model ID appears on several servers.")
            fieldLabel("Display name")
            TextField("Provider name (e.g. LM Studio, Ollama, LiteLLM)", text: $name)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15 * appFontScale))
                .accessibilityLabel("OpenAI-compatible provider name")
            fieldLabel("Base URL")
            TextField("http://localhost:11434/v1", text: $baseURL)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15 * appFontScale, design: .monospaced))
                .accessibilityLabel("OpenAI-compatible base URL")
            fieldLabel("API key (optional for local servers)")
            HStack(spacing: 7) {
                Group {
                    if showKey { TextField("API key (optional)", text: $apiKey) }
                    else { SecureField("API key (optional)", text: $apiKey) }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 15 * appFontScale))
                .accessibilityLabel("OpenAI-compatible API key")
                Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye") }
                    .buttonStyle(.borderless)
                    .help(showKey ? "Hide API key" : "Show API key")
                Button("Paste") {
                    if let pasted = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !pasted.isEmpty {
                        apiKey = pasted
                        showKey = false
                    }
                }
                .controlSize(.small)
                if !apiKey.isEmpty {
                    Button("Clear") { apiKey = "" }
                        .controlSize(.small)
                }
            }
            caption(keyCaption)
            HStack(spacing: 8) {
                Button { retrieveModels() } label: {
                    HStack(spacing: 5) {
                        if loadingModels { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.triangle.2.circlepath") }
                        Text(loadingModels ? "Retrieving Models…" : "Retrieve Models")
                    }
                }
                .controlSize(.regular)
                .disabled(loadingModels || baseURLIssue != nil)
                .help("Call GET {Base URL}/models with this endpoint and optional API key")
                if let modelsFetchedAt {
                    Text("Retrieved \(modelsFetchedAt.formatted(date: .omitted, time: .shortened))")
                        .appFont(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }
            fieldLabel("Model")
            if models.isEmpty {
                TextField("Type a model ID or press Retrieve Models", text: $selectedModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15 * appFontScale, design: .monospaced))
                    .accessibilityLabel("OpenAI-compatible model")
            } else {
                Picker("Model", selection: $selectedModel) {
                    Text("Choose a model").tag("")
                    ForEach(models) { item in
                        Text(item.title).tag(item.id)
                    }
                }
                .labelsHidden()
                .controlSize(.regular)
                .accessibilityLabel("OpenAI-compatible model")
            }
            if !models.isEmpty {
                caption("\(models.count) model\(models.count == 1 ? "" : "s") retrieved from this endpoint; cached in settings.sqlite3 for instant reopening.")
            }
            if let statusMessage {
                Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle")
                    .appFont(.caption)
                    .foregroundStyle(statusIsError ? Color.orange : Color.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(editingID == nil ? "Add Provider" : "Save Changes") { saveProvider() }
                    .buttonStyle(.borderedProminent)
                    .tint(appAccent)
                    .controlSize(.regular)
                if editingID != nil {
                    Button("Cancel") { resetForm() }
                        .controlSize(.regular)
                }
                Spacer(minLength: 4)
            }
            Divider().opacity(0.45)
            fieldLabel("Saved OpenAI-compatible providers")
            if providers.isEmpty {
                caption("No OpenAI-compatible providers added yet. Fill in a name, Base URL and optional key, retrieve models, then press Add Provider.")
            } else {
                VStack(spacing: 6) {
                    ForEach(providers) { provider in
                        providerRow(provider)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
        .onAppear { reloadProviders() }
    }

    private var keyCaption: String {
        if let fingerprint = savedKeyFingerprint, !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let typed = AITokenStore.fingerprint(apiKey), typed == fingerprint {
                return "Key saved for this endpoint in the protected SQLite tokens table · ends in \(fingerprint)."
            }
            return "A key is saved for this endpoint (ends in \(fingerprint)); the field has a new key — press Add Provider / Save Changes to store it."
        }
        if let fingerprint = savedKeyFingerprint {
            return "Key saved for this endpoint · ends in \(fingerprint)."
        }
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Key entered — press Add Provider / Save Changes to store it for this endpoint."
        }
        return "No key saved for this endpoint; optional for local servers, usually required for hosted gateways."
    }

    private func providerRow(_ provider: OpenAICompatibleProvider) -> some View {
        let token = AITokenStore.token(provider: .custom, baseURL: provider.normalizedBaseURL)
        let fingerprint = AITokenStore.fingerprint(token)
        let cached = ModelCatalogCache.load(provider: .custom, baseURL: provider.normalizedBaseURL)
        let model = provider.trimmedModel
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: token.isEmpty ? "bolt.circle" : "key.circle.fill")
                    .foregroundStyle(token.isEmpty ? appAccent : Color.green)
                    .help(token.isEmpty ? "No API key saved for this endpoint (optional)" : "API key saved in protected SQLite tokens table")
                VStack(alignment: .leading, spacing: 1) {
                    Text(provider.displayName)
                        .appFont(.caption, weight: .semibold)
                        .lineLimit(1)
                    Text(provider.normalizedBaseURL)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(rowDetail(model: model, fingerprint: fingerprint, cached: cached))
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Button("Use with AI") { use(provider) }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(appAccent)
                    .disabled(model.isEmpty)
                    .help(model.isEmpty ? "Choose a model with Retrieve Models, then save the provider before using it" : "Make this provider and model the active AI Settings choice and save it")
                Button("Edit") { loadIntoForm(provider) }
                    .controlSize(.small)
                Button("Delete") { delete(provider) }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.028), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func rowDetail(model: String, fingerprint: String?, cached: ModelCatalogCache.Lookup?) -> String {
        var parts: [String] = []
        parts.append(model.isEmpty ? "No model selected" : "Model: \(model)")
        parts.append(fingerprint == nil ? "No API key (optional)" : "Key saved · ends in \(fingerprint ?? "")")
        if let cached { parts.append("\(cached.models.count) cached models") }
        return parts.joined(separator: " · ")
    }

    private func reloadProviders() {
        if !loaded { loaded = true }
        providers = OpenAICompatibleProviderStore.load()
    }

    private func loadIntoForm(_ provider: OpenAICompatibleProvider) {
        editingID = provider.id
        editingOriginalBase = provider.normalizedBaseURL
        name = provider.name
        baseURL = provider.normalizedBaseURL
        apiKey = AITokenStore.token(provider: .custom, baseURL: provider.normalizedBaseURL)
        showKey = false
        selectedModel = provider.trimmedModel
        if let cached = ModelCatalogCache.load(provider: .custom, baseURL: provider.normalizedBaseURL) {
            models = cached.models
            modelsFetchedAt = cached.fetchedAt
        } else {
            models = []
            modelsFetchedAt = nil
        }
        statusMessage = nil
        statusIsError = false
    }

    private func resetForm() {
        editingID = nil
        editingOriginalBase = nil
        name = ""
        baseURL = ""
        apiKey = ""
        showKey = false
        selectedModel = ""
        models = []
        modelsFetchedAt = nil
        statusMessage = nil
        statusIsError = false
    }

    private func retrieveModels() {
        guard !loadingModels else { return }
        if let issue = baseURLIssue {
            statusMessage = issue; statusIsError = true; return
        }
        loadingModels = true
        statusMessage = nil
        statusIsError = false
        let base = normalizedBase
        let typedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = typedKey.isEmpty ? AITokenStore.token(provider: .custom, baseURL: base) : typedKey
        Task {
            do {
                let fetched = try await OpenAICompatibleProviderStore.retrieveModels(baseURL: base, key: key)
                models = fetched
                modelsFetchedAt = Date()
                loadingModels = false
                if fetched.isEmpty {
                    selectedModel = ""
                    statusMessage = "The endpoint returned no models. Check that \(base)/models exists and the API key is valid."
                    statusIsError = true
                } else {
                    if selectedModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !fetched.contains(where: { $0.id == selectedModel }) {
                        selectedModel = ModelCatalog.preferredModel(for: .custom, from: fetched, current: selectedModel) ?? fetched[0].id
                    }
                    statusMessage = "Retrieved \(fetched.count) model\(fetched.count == 1 ? "" : "s") from \(base)."
                    statusIsError = false
                }
            } catch {
                loadingModels = false
                modelsFetchedAt = nil
                statusMessage = "Could not retrieve models: \(error.localizedDescription)"
                statusIsError = true
            }
        }
    }

    private func saveProvider() {
        let trimmed = trimmedName
        guard !trimmed.isEmpty else {
            statusMessage = "Enter a display name for this provider (for example LM Studio or LiteLLM)."
            statusIsError = true
            return
        }
        if let issue = baseURLIssue {
            statusMessage = issue; statusIsError = true; return
        }
        let base = normalizedBase
        let model = selectedModel.trimmingCharacters(in: .whitespacesAndNewlines)
        var provider: OpenAICompatibleProvider
        if let editingID, let existing = providers.first(where: { $0.id == editingID }) {
            provider = existing
        } else if let existing = providers.first(where: { $0.normalizedBaseURL == base }) {
            provider = existing
        } else {
            provider = OpenAICompatibleProvider(name: trimmed, baseURL: base, defaultModel: model)
        }
        provider.name = trimmed
        provider.baseURL = base
        provider.defaultModel = model
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let newAccount = AITokenStore.customAccount(forBaseURL: base)
        if !key.isEmpty {
            guard AITokenStore.save(key, account: newAccount) else {
                statusMessage = "Could not save the API key to the protected SQLite tokens table."
                statusIsError = true
                return
            }
        } else if let editingID, providers.contains(where: { $0.id == editingID }) {
            AITokenStore.delete(account: newAccount)
        }
        if let original = editingOriginalBase, original != base {
            AITokenStore.delete(account: AITokenStore.customAccount(forBaseURL: original))
        }
        providers = OpenAICompatibleProviderStore.upsert(provider)
        if let saved = providers.first(where: { $0.id == provider.id || $0.normalizedBaseURL == base }) {
            editingID = saved.id
            editingOriginalBase = saved.normalizedBaseURL
            statusMessage = model.isEmpty
                ? "Saved \(saved.displayName). Retrieve models and choose a model before pressing Use with AI."
                : "Saved \(saved.displayName) · \(model). Press Use with AI to activate it."
        } else {
            statusMessage = "Saved \(provider.displayName)."
        }
        statusIsError = false
    }

    private func use(_ provider: OpenAICompatibleProvider) {
        guard !provider.trimmedModel.isEmpty else {
            statusMessage = "Choose a model for \(provider.displayName) first: Retrieve Models, pick one, then press Save Changes."
            statusIsError = true
            return
        }
        onUse(provider)
    }

    private func delete(_ provider: OpenAICompatibleProvider) {
        providers = OpenAICompatibleProviderStore.remove(id: provider.id)
        AITokenStore.delete(account: provider.tokenAccount)
        if editingID == provider.id { resetForm() }
        statusMessage = "Removed \(provider.displayName) and its saved endpoint key."
        statusIsError = false
    }

    private func bodyText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 15 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.86))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13 * appFontScale))
            .foregroundStyle(Color.primary.opacity(0.68))
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(1.5)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14.5 * appFontScale, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.86))
    }
}
