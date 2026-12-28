import Foundation

/// One entry in the Kanban card model dropdown: either Standard (use the
/// project's remembered model) or a concrete model id.
struct KanbanModelOption: Identifiable, Equatable, Hashable {
    let id: String
    let label: String

    static let standard = KanbanModelOption(id: "", label: "Standard (project model)")
}

/// Builds the model list for the Kanban task editor from the saved AI settings,
/// saved profiles and the cached provider model catalogs (Settings → AI →
/// Refresh Models). Models are listed by id because a card override only
/// replaces the model — provider, key and endpoint stay the project's.
enum KanbanModelOptions {
    static func build(
        current: String?,
        saved: [(provider: String, model: String)],
        cached: [(provider: String, models: [ProviderModel])]
    ) -> [KanbanModelOption] {
        var options: [KanbanModelOption] = [.standard]
        var seen = Set<String>()
        func add(_ id: String, label: String) {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return }
            options.append(KanbanModelOption(id: trimmed, label: label))
        }
        for item in saved {
            add(item.model, label: "\(item.provider) · \(item.model)")
        }
        for entry in cached {
            for model in entry.models {
                let name = (model.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let label = name.isEmpty || name == model.id ? "\(entry.provider) · \(model.id)" : "\(entry.provider) · \(name) (\(model.id))"
                add(model.id, label: label)
            }
        }
        if let current {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            add(trimmed, label: "\(trimmed) · current card override")
        }
        let rest = options.dropFirst().sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        return [.standard] + rest
    }

    static func available(current: String? = nil, settings: AISettings = AISettingsStore.load()) -> [KanbanModelOption] {
        let profiles = AIProfileStore.loadOrSeed(from: settings)
        var saved: [(provider: String, model: String)] = []
        if !settings.trimmedModel.isEmpty {
            saved.append((settings.provider.rawValue, settings.trimmedModel))
        }
        for profile in profiles where !profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            saved.append((profile.provider.rawValue, profile.model.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        var cached: [(provider: String, models: [ProviderModel])] = []
        var seenKeys = Set<String>()
        let pairs: [(AIProviderKind, String)] = [(settings.provider, settings.trimmedBaseURL.isEmpty ? settings.provider.defaultBaseURL : settings.trimmedBaseURL)] + profiles.map { ($0.provider, $0.baseURL) }
        for (provider, base) in pairs {
            let key = "\(provider.rawValue)|\(base)"
            guard seenKeys.insert(key).inserted else { continue }
            if let lookup = ModelCatalogCache.load(provider: provider, baseURL: base) {
                cached.append((provider.rawValue, lookup.models))
            }
        }
        return build(current: current, saved: saved, cached: cached)
    }
}
