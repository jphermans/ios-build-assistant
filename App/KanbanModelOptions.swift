import Foundation

/// One entry in the Kanban card provider/model dropdown: Standard (use the
/// project's remembered provider/model) or a concrete provider + model choice.
struct KanbanModelOption: Identifiable, Equatable, Hashable {
    let id: String
    let label: String

    static let standard = KanbanModelOption(id: "", label: "Standard (project model)")
}

/// A per-card provider + model selection stored in `KanbanTask.modelOverride`.
/// Encoded so switching providers on one card also switches its endpoint and
/// API key lookup. Older plain strings ("gpt-5-mini") remain supported as a
/// model-only override on the project's remembered provider.
struct KanbanCardModelOverride: Codable, Equatable, Hashable {
    var provider: String
    var baseURL: String
    var model: String

    static let encodedPrefix = "kanban-v2:"

    init(provider: String, baseURL: String, model: String) {
        self.provider = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = Self.normalizedBaseURL(provider: self.provider, baseURL: baseURL)
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var kind: AIProviderKind? { AIProviderKind(rawValue: provider) }

    /// Canonical endpoint used for both settings and token lookup. Local
    /// providers ignore custom endpoints; HTTP providers trim trailing slashes.
    static func normalizedBaseURL(provider: String, baseURL: String) -> String {
        let kind = AIProviderKind(rawValue: provider)
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .codex || kind == .appleLocal { return kind?.defaultBaseURL ?? "" }
        let fallback = kind?.defaultBaseURL ?? ""
        if trimmed.isEmpty { return fallback }
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    var trimmedModel: String { model.trimmingCharacters(in: .whitespacesAndNewlines) }

    var displayModel: String {
        let m = trimmedModel
        if m.isEmpty { return "default model" }
        return m
    }

    var displayLabel: String { "\(provider) · \(displayModel)" }

    var settings: AISettings? {
        guard let kind else { return nil }
        return AISettings(provider: kind, baseURL: Self.normalizedBaseURL(provider: provider, baseURL: baseURL), model: trimmedModel)
    }

    var encoded: String {
        let encoder = JSONEncoder()
        // Sorted keys keep the id byte-identical for the same provider,
        // endpoint and model. Without it Foundation's JSON encoder emits the
        // keys in a per-process order, so an override stored on a card would
        // stop matching its dropdown option after an app restart.
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return Self.encodedPrefix }
        let base64 = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Self.encodedPrefix + base64
    }

    static func decode(_ raw: String?) -> KanbanCardModelOverride? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              trimmed.hasPrefix(encodedPrefix) else { return nil }
        var base64 = String(trimmed.dropFirst(encodedPrefix.count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        guard let data = Data(base64Encoded: base64),
              let decoded = try? JSONDecoder().decode(KanbanCardModelOverride.self, from: data),
              AIProviderKind(rawValue: decoded.provider) != nil else { return nil }
        return KanbanCardModelOverride(provider: decoded.provider, baseURL: decoded.baseURL, model: decoded.model)
    }

    /// The canonical text for a stored override. Overrides written by an
    /// earlier version used a different JSON key order, so re-encoding a
    /// decoded override keeps it matching its dropdown option.
    static func canonicalText(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return "" }
        return decode(trimmed)?.encoded ?? trimmed
    }
}

/// Builds the provider/model list for the Kanban task editor from the saved AI
/// settings, saved profiles and the cached provider model catalogs
/// (Settings → AI → Refresh Models). Each choice carries its provider, endpoint
/// and model so a card can use another provider without changing the project's
/// remembered provider/model.
enum KanbanModelOptions {
    static func build(
        current: String?,
        saved: [(provider: String, baseURL: String, model: String)],
        cached: [(provider: String, baseURL: String, models: [ProviderModel])]
    ) -> [KanbanModelOption] {
        var options: [KanbanModelOption] = [.standard]
        var seen = Set<String>()
        func add(provider: String, baseURL: String, model: String, label: String) {
            let providerName = provider.trimmingCharacters(in: .whitespacesAndNewlines)
            let modelName = model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !providerName.isEmpty else { return }
            // Local Codex can run with its default model (empty id); other
            // providers need an explicit model id.
            if modelName.isEmpty && providerName != AIProviderKind.codex.rawValue { return }
            let choice = KanbanCardModelOverride(provider: providerName, baseURL: baseURL, model: modelName)
            let id = choice.encoded
            guard seen.insert(id).inserted else { return }
            options.append(KanbanModelOption(id: id, label: label))
        }
        for item in saved {
            let modelName = item.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = modelName.isEmpty ? "\(item.provider) · default model" : "\(item.provider) · \(modelName)"
            add(provider: item.provider, baseURL: item.baseURL, model: modelName, label: label)
        }
        for entry in cached {
            for model in entry.models {
                let modelID = model.id.trimmingCharacters(in: .whitespacesAndNewlines)
                if entry.provider == AIProviderKind.codex.rawValue, CodexOAuth.isAuxiliaryGenerationModel(modelID) { continue }
                let name = (model.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = name.isEmpty || name == model.id
                    ? "\(entry.provider) · \(model.id)"
                    : "\(entry.provider) · \(name) (\(model.id))"
                add(provider: entry.provider, baseURL: entry.baseURL, model: modelID, label: label)
            }
        }
        if let current {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if let choice = KanbanCardModelOverride.decode(trimmed) {
                    let id = choice.encoded
                    if seen.insert(id).inserted {
                        options.append(KanbanModelOption(id: id, label: "\(choice.displayLabel) · current card override"))
                    }
                } else if seen.insert(trimmed).inserted {
                    // Legacy model-only override from an older card. Add the
                    // provider hint when its model appears in saved/cached lists.
                    let hint = saved.first { $0.model.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmed) == .orderedSame }?.provider
                        ?? cached.first { entry in entry.models.contains { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame } }?.provider
                    let label = hint.map { "\($0) · \(trimmed) · current card override" } ?? "\(trimmed) · current card override"
                    options.append(KanbanModelOption(id: trimmed, label: label))
                }
            }
        }
        let rest = options.dropFirst().sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        return [.standard] + rest
    }

    /// Infers the provider a legacy plain model override (stored before
    /// provider+model choices were encoded) belonged to. Older cards only kept
    /// a model id while the dropdown showed "Provider · model"; without this a
    /// card choosing "DeepSeek · deepseek-flash" on a Codex project still sent
    /// deepseek-flash to Codex OAuth and failed with HTTP 400. Prefer a unique
    /// saved profile/settings match, then cached catalogs, then the project's
    /// own provider if it lists the model.
    static func inferredLegacyOverride(
        modelID: String,
        project: AISettings,
        savedMatches: [(provider: String, baseURL: String)],
        catalogMatches: [(provider: String, baseURL: String)]
    ) -> KanbanCardModelOverride? {
        let model = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return nil }
        func key(_ provider: String, _ baseURL: String) -> String {
            let p = provider.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(p)|\(KanbanCardModelOverride.normalizedBaseURL(provider: p, baseURL: baseURL))"
        }
        func unique(_ items: [(provider: String, baseURL: String)]) -> [(provider: String, baseURL: String)] {
            var seen = Set<String>()
            var result: [(provider: String, baseURL: String)] = []
            for item in items {
                let provider = item.provider.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !provider.isEmpty else { continue }
                let normalizedBase = KanbanCardModelOverride.normalizedBaseURL(provider: provider, baseURL: item.baseURL)
                guard seen.insert(key(provider, normalizedBase)).inserted else { continue }
                result.append((provider, normalizedBase))
            }
            return result
        }
        let saved = unique(savedMatches)
        let catalog = unique(catalogMatches)
        let projectKey = key(project.provider.rawValue, project.trimmedBaseURL.isEmpty ? project.provider.defaultBaseURL : project.trimmedBaseURL)
        let candidates = saved + catalog
        guard !candidates.isEmpty else { return nil }
        if let projectMatch = candidates.first(where: { key($0.provider, $0.baseURL) == projectKey }) {
            return KanbanCardModelOverride(provider: projectMatch.provider, baseURL: projectMatch.baseURL, model: model)
        }
        let chosen = saved.first ?? catalog.first!
        return KanbanCardModelOverride(provider: chosen.provider, baseURL: chosen.baseURL, model: model)
    }

    static func available(current: String? = nil, settings: AISettings = AISettingsStore.load()) -> [KanbanModelOption] {
        let profiles = AIProfileStore.loadOrSeed(from: settings)
        func endpoint(_ provider: AIProviderKind, _ raw: String) -> String {
            KanbanCardModelOverride.normalizedBaseURL(provider: provider.rawValue, baseURL: raw)
        }
        var saved: [(provider: String, baseURL: String, model: String)] = []
        let settingsBase = endpoint(settings.provider, settings.trimmedBaseURL)
        if !settings.trimmedModel.isEmpty || settings.provider == .codex {
            saved.append((settings.provider.rawValue, settingsBase, settings.trimmedModel))
        }
        for profile in profiles {
            let trimmedModel = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedModel.isEmpty || profile.provider == .codex {
                saved.append((profile.provider.rawValue, endpoint(profile.provider, profile.baseURL), trimmedModel))
            }
        }
        var cached: [(provider: String, baseURL: String, models: [ProviderModel])] = []
        var seenKeys = Set<String>()
        let pairs: [(AIProviderKind, String)] = [(settings.provider, settingsBase)] + profiles.map { ($0.provider, endpoint($0.provider, $0.baseURL)) }
        for (provider, base) in pairs {
            let key = "\(provider.rawValue)|\(base)"
            guard seenKeys.insert(key).inserted else { continue }
            if let lookup = ModelCatalogCache.load(provider: provider, baseURL: base) {
                cached.append((provider.rawValue, base, lookup.models))
            }
        }
        return build(current: current, saved: saved, cached: cached)
    }
}
