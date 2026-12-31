import Foundation

enum ModelCategory: String, CaseIterable, Codable, Hashable {
    case code = "Code"
    case image = "Image"
    case other = "Other"

    var symbolName: String {
        switch self {
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .image: return "photo"
        case .other: return "text.bubble"
        }
    }
}

struct ProviderModel: Identifiable, Hashable, Codable {
    let id: String
    let name: String?
    /// true when the provider's metadata says this model is free (e.g. OpenRouter
    /// $0 pricing or a `:free` variant); nil when the provider publishes no
    /// per-model pricing/free information.
    let isFree: Bool?
    /// Broad purpose label shown in model lists: Code, Image or Other.
    let category: ModelCategory

    init(id: String, name: String?, isFree: Bool? = nil, category: ModelCategory = .other) {
        self.id = id
        self.name = name
        self.isFree = isFree
        self.category = category
    }

    var title: String {
        if let name, !name.isEmpty, name.caseInsensitiveCompare(id) != .orderedSame {
            return "\(id) — \(name)"
        }
        return id
    }

    var searchText: String {
        "\(id) \(name ?? "")".lowercased()
    }
}

/// Loads the model list from the selected provider's real models endpoint.
/// Nothing here assumes a model still exists: every model shown to the user
/// comes from the provider's response.
enum ModelCatalog {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    static func fetchModels(settings: AISettings, token: String, session: URLSession? = nil) async throws -> [ProviderModel] {
        let provider = settings.provider
        if provider == .appleLocal {
            let result = [ProviderModel(id: "system", name: "Apple Intelligence (on-device)", isFree: true, category: .code)]
            ModelCatalogCache.save(provider: .appleLocal, baseURL: "", models: result)
            return result
        }
        if provider == .codex {
            guard CodexOAuth.isConnected() else {
                throw AgentError.configuration("Sign in with ChatGPT in AI Settings → Codex CLI (local) to load Codex subscription models, or type a model ID (default \(CodexOAuth.defaultModel)).")
            }
            let slugs = try await CodexOAuth.fetchModels(session: session ?? .shared)
            let usable = slugs.filter { !CodexOAuth.isAuxiliaryGenerationModel($0) }
            let result = (usable.isEmpty ? slugs : usable).map { ProviderModel(id: $0, name: $0, isFree: false, category: .code) }
            let base = settings.trimmedBaseURL.isEmpty ? provider.defaultBaseURL : (settings.trimmedBaseURL.hasSuffix("/") ? String(settings.trimmedBaseURL.dropLast()) : settings.trimmedBaseURL)
            ModelCatalogCache.save(provider: .codex, baseURL: base, models: result)
            return result
        }
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = settings.trimmedBaseURL.hasSuffix("/") ? String(settings.trimmedBaseURL.dropLast()) : settings.trimmedBaseURL
        // Start the local model server (LM Studio / Ollama) when refreshing a
        // stopped local endpoint's model list, instead of failing the fetch.
        if !LocalModelServer.autoStartGloballyDisabled {
            await LocalModelServer.ensureRunning(baseURL: base, session: session)
        }
        guard let baseURL = URL(string: base),
              let scheme = baseURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = baseURL.host(), !host.isEmpty else {
            throw AgentError.configuration("Enter a valid http(s) base URL before loading models.")
        }
        if provider.requiresKey && key.isEmpty {
            throw AgentError.configuration("Enter an API key for \(provider.rawValue) first, then load models.")
        }
        switch provider.apiFormat {
        case .openAI:
            return try await fetchOpenAICompatible(provider: provider, base: base, key: key, session: session)
        case .anthropic:
            return try await fetchAnthropic(base: base, key: key, session: session)
        case .google:
            return try await fetchGoogle(base: base, key: key, session: session)
        case .foundationModels:
            return [ProviderModel(id: "system", name: "Apple Intelligence (on-device)", isFree: true, category: .code)]
        }
    }

    /// Preferred model IDs for each provider, used only when they exist in the
    /// live list. Nothing is guessed or sent unless the provider offered it.
    static func preferredModelIDs(for provider: AIProviderKind) -> [String] {
        switch provider {
        case .openAI:
            return ["gpt-4o-mini", "gpt-4.1-mini", "gpt-4o", "gpt-4.1"]
        case .anthropic:
            return ["claude-sonnet-4-6", "claude-sonnet-4-20250514", "claude-sonnet-4-0", "claude-3-5-sonnet-latest", "claude-3-5-haiku-latest", "claude-opus-5-5"]
        case .google:
            return ["gemini-2.5-flash", "gemini-2.5-flash-lite", "gemini-2.5-pro", "gemini-2.0-flash"]
        case .openRouter:
            return [
                "openai/gpt-4o-mini", "google/gemini-2.5-flash-lite", "anthropic/claude-sonnet-4.6", "openai/gpt-4.1-mini",
                "z-ai/glm-5.3:free", "nvidia/nemotron-3.5-lightning:free", "google/gemma-4-31b-it:free",
            ]
        case .xAI:
            return ["grok-3-mini", "grok-4", "grok-3"]
        case .groq:
            return ["llama-3.3-70b-versatile", "llama-3.1-8b-instant", "qwen/qwen3-32b"]
        case .nvidia:
            return ["deepseek-ai/deepseek-v4-flash", "moonshotai/kimi-k3.1-pro", "qwen/qwen4-35b-a3b", "z-ai/glm-5.3-flash"]
        case .mistral:
            return ["mistral-large-latest", "mistral-medium-latest", "codestral-latest", "mistral-small-latest"]
        case .deepSeek:
            return ["deepseek-flash", "deepseek-v4-pro", "deepseek-chat", "deepseek-reasoner"]
        case .together:
            return ["openai/gpt-oss-120b", "meta-models/Muse-Glimmer-30B", "MiniMaxAI/MiniMax-M3.1-Flash"]
        case .cerebras:
            return ["llama-3.3-70b", "gpt-oss-120b", "qwen-3-32b"]
        case .sambaNova:
            return ["GLM-5.3", "gpt-oss-120b", "MiniMax-M3.1-Flash", "gemma-4-31B-it"]
        case .fireworks:
            return ["accounts/fireworks/models/deepseek-v3", "accounts/fireworks/models/llama-v3p3-70b-instruct"]
        case .nebius:
            return ["deepseek-ai/DeepSeek-V3", "meta-llama/Llama-3.3-70B-Instruct"]
        case .moonshot:
            return ["kimi-latest", "moonshot-v1-8k", "kimi-k2-0711-preview"]
        case .qwen:
            return ["qwen-plus", "qwen-max", "qwen-turbo", "qwen3-coder-plus"]
        case .zhipuAI:
            return ["glm-4.7-flash", "glm-4.5-flash", "glm-4.6", "glm-4.5"]
        case .cloudflareWorkersAI:
            return ["@cf/meta/llama-3.3-70b-instruct-fp8-fast", "@cf/meta/llama-3.1-8b-instruct", "@cf/qwen/qwen2.5-coder-32b-instruct"]
        case .cohere:
            return ["command-a-03-2025", "command-r-plus-08-2024", "command-r-08-2024"]
        case .huggingFace:
            return ["meta-llama/Llama-3.3-70B-Instruct", "Qwen/Qwen2.5-Coder-32B-Instruct", "mistralai/Mistral-Small-24B-Instruct-2501"]
        case .siliconFlow:
            return ["Qwen/Qwen3-8B", "deepseek-ai/DeepSeek-R1-Distill-Qwen-7B", "Qwen/Qwen2.5-7B-Instruct"]
        case .custom:
            return []
        default:
            return []
        }
    }
    /// Heuristic vision-input detection for the New Project reference image
    /// warning. Providers with universally multimodal current model lines
    /// (Anthropic, Gemini) are trusted; elsewhere well-known vision families
    /// are matched by id. Unknown models return false so the UI can warn rather
    /// than fail silently; the provider remains the source of truth.
    static func supportsVision(provider: AIProviderKind, modelID: String) -> Bool {
        let lower = modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        switch provider {
        case .anthropic, .google:
            return true
        default:
            break
        }
        let textOnlySignals = [
            "deepseek-chat", "deepseek-reasoner", "deepseek-v3", "deepseek-r1", "deepseek-v4",
            "codestral", "gpt-oss", "llama-3.1-8b", "llama-3.3-70b", "qwen3-coder",
        ]
        if textOnlySignals.contains(where: { lower.contains($0) }) && !lower.contains("vision") && !lower.contains("-vl") && !lower.contains("omni") {
            return false
        }
        let visionSignals = [
            "gpt-4o", "gpt-4.1", "gpt-4.5", "gpt-5", "chatgpt-4o", "o1", "o3", "o4",
            "claude", "gemini", "gemma-3", "gemma-4", "grok-2-vision", "grok-3", "grok-4",
            "vision", "-vl", "qwen-vl", "qwen2.5-vl", "qwen3-vl", "qwen-omni", "llava",
            "pixtral", "llama-3.2", "llama-4", "internvl", "minicpm-v", "glm-4v", "glm-4.1v",
            "glm-4.5v", "molmo", "kimi-vl", "phi-3.5-vision", "phi-4-multimodal", "multimodal",
            "mistral-small-3.1", "mistral-medium", "seed-1.6", "doubao-vision", "omni",
        ]
        return visionSignals.contains(where: { lower.contains($0) })
    }

    /// Uses the saved model when it is still offered, otherwise returns the
    /// first preferred model that exists in the loaded list. Preferences are
    /// only preferences — they are always verified against the live list.
    static func preferredModel(for provider: AIProviderKind, from models: [ProviderModel], current: String) -> String? {
        let ids = Set(models.map(\.id))
        let trimmedCurrent = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCurrent.isEmpty, ids.contains(trimmedCurrent) { return trimmedCurrent }
        if provider == .codex, let pick = CodexOAuth.automaticModel(from: models.map(\.id)) { return pick }
        let preferences = preferredModelIDs(for: provider)
        for candidate in preferences where ids.contains(candidate) { return candidate }
        let stable = models.filter {
            let lower = $0.id.lowercased()
            return !lower.contains("preview") && !lower.contains("experimental") && !lower.contains("snapshot")
        }
        if provider == .openAI {
            if let chat = stable.first(where: {
                let lower = $0.id.lowercased()
                let prefix = lower.hasPrefix("gpt-") || lower.hasPrefix("chatgpt-") || lower.hasPrefix("o1") || lower.hasPrefix("o3") || lower.hasPrefix("o4")
                return prefix && !lower.contains("codex") && !lower.contains("search") && !lower.contains("research")
            }) {
                return chat.id
            }
        }
        if provider == .anthropic, let sonnet = stable.first(where: { $0.id.lowercased().contains("sonnet") }) {
            return sonnet.id
        }
        if provider == .google, let flash = stable.first(where: {
            let lower = $0.id.lowercased()
            return lower.contains("flash") && !lower.contains("lite") && !lower.contains("preview")
        }) {
            return flash.id
        }
        if let first = stable.first(where: { !$0.id.lowercased().contains("codex") }) { return first.id }
        return models.first(where: { !$0.id.lowercased().contains("codex") })?.id ?? models.first?.id
    }

    // MARK: - OpenAI-compatible (OpenAI, OpenRouter, xAI, Groq, Custom)

    private static func fetchOpenAICompatible(provider: AIProviderKind, base: String, key: String, session: URLSession?) async throws -> [ProviderModel] {
        var query = ""
        if provider == .openRouter { query = "?limit=500" }
        guard let firstURL = URL(string: base + "/models" + query) else {
            throw AgentError.configuration("Enter a valid base URL before loading models.")
        }
        var headers: [String: String] = [:]
        let requestKey = key.isEmpty ? (provider.anonymousToken ?? "") : key
        if !requestKey.isEmpty { headers["Authorization"] = "Bearer \(requestKey)" }
        for (name, value) in provider.extraRequestHeaders { headers[name] = value }
        if provider == .openRouter {
            headers["HTTP-Referer"] = "https://github.com/jphermans/ios-build-assistant"
            headers["X-Title"] = "iOS Build Assistant"
        }
        var models: [ProviderModel] = []
        var codingModels: [ProviderModel] = []
        var nextURL: URL? = firstURL
        var seenURLs = Set<String>()
        for _ in 0..<5 {
            guard let url = nextURL, seenURLs.insert(url.absoluteString).inserted else { break }
            let data = try await get(url, headers: headers, session: session)
            guard let jsonObject = try? JSONSerialization.jsonObject(with: data) else {
                throw AgentError.invalidResponse("The provider returned an unexpected models response.")
            }
            let json = jsonObject as? [String: Any]
            let raw: [[String: Any]]
            if let json {
                raw = json["data"] as? [[String: Any]] ?? []
            } else if let array = jsonObject as? [[String: Any]] {
                raw = array
            } else {
                throw AgentError.invalidResponse("The provider returned an unexpected models response.")
            }
            for item in raw {
                guard let id = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { continue }
                if provider != .custom {
                    if !provider.modelSupportsChatEndpoint(id) { continue }
                    if let endpoints = item["supported_endpoints"] as? [String], !endpoints.isEmpty,
                       !endpoints.contains(where: { $0.lowercased().contains("/chat/completions") }) { continue }
                }
                if provider == .openRouter {
                    guard isOpenRouterChatModel(item) else { continue }
                } else if provider != .custom {
                    if let type = (item["type"] as? String)?.lowercased(),
                       ["embedding", "image", "audio", "video", "moderation", "rerank", "tts", "speech"].contains(type) { continue }
                    if let capabilities = item["capabilities"] as? [String: Any],
                       let supportsChat = capabilities["completion_chat"] as? Bool, !supportsChat { continue }
                    if let outputs = item["output_modalities"] as? [String], !outputs.contains("text") { continue }
                    guard looksLikeChatModel(id) else { continue }
                }
                let name = (item["name"] as? String) ?? (item["display_name"] as? String)
                let description = item["description"] as? String
                let model = ProviderModel(id: id, name: name, isFree: freeInfo(for: item, id: id, provider: provider), category: classifyCategory(id: id, name: name, description: description))
                models.append(model)
                if isCodingModel(id: id, name: name, description: description, provider: provider) {
                    codingModels.append(model)
                }
            }
            if provider == .openRouter,
               let json,
               let links = json["links"] as? [String: Any],
               let next = links["next"] as? String, !next.isEmpty,
               let resolved = URL(string: next, relativeTo: url)?.absoluteURL {
                nextURL = resolved
            } else {
                nextURL = nil
            }
        }
        let selected: [ProviderModel]
        if provider == .custom {
            selected = models
        } else if !codingModels.isEmpty {
            selected = codingModels
        } else {
            selected = models
        }
        let result = sortedUnique(selected)
        ModelCatalogCache.save(provider: provider, baseURL: base, models: result)
        return result
    }

    /// Keeps the picker focused on models suitable for writing Swift code.
    /// Provider-native coding families are trusted directly; aggregators with
    /// hundreds of niche models are filtered by known coding families, model
    /// size and catalogue descriptions. Roleplay/creative-only models and tiny
    /// models are excluded. Custom endpoints are never filtered.
    /// Broad category shown in model lists: Image generation models are
    /// labelled Image, coding-capable chat models Code, everything else Other.
    /// Image takes precedence (e.g. gpt-image-*, gemini-*-image, flux, dall-e).
    static func classifyCategory(id: String, name: String?, description: String? = nil) -> ModelCategory {
        let idName = (id + " " + (name ?? "")).lowercased()
        let desc = (description ?? "").lowercased()
        let imageSignals = [
            "image", "flux", "dall-e", "dalle", "stable-diffusion", "sdxl", "imagen", "midjourney",
            "seedream", "cogview", "recraft", "ideogram", "kolors", "wanx", "kandinsky", "playground-v",
            "realvis", "juggernaut", "text-to-image", "t2i", "picture", "photo", "sd3", "sd-3",
        ]
        if imageSignals.contains(where: { idName.contains($0) }) { return .image }
        if ["text-to-image", "image generation", "generates images", "image model", "diffusion model"].contains(where: { desc.contains($0) }) { return .image }
        let codeSignals = [
            "coder", "coding", "code", "starcoder", "codestral", "devstral", "deepseek", "qwen", "qwq",
            "glm", "kimi", "claude", "gpt", "o1", "o3", "o4", "gemini", "gemma", "grok", "llama",
            "mistral", "magistral", "nemotron", "phi", "granite", "flint", "laguna", "minimax", "poolside",
            "command", "nova", "jamba", "hermes", "r1", "reason", "codex", "sonnet", "opus", "haiku",
        ]
        if codeSignals.contains(where: { idName.contains($0) }) { return .code }
        return .other
    }

    private static func isCodingModel(id: String, name: String?, description: String?, provider: AIProviderKind) -> Bool {
        let category = classifyCategory(id: id, name: name, description: description)
        if category == .image { return false }
        if provider == .custom || provider.isExtendedGateway { return true }
        switch provider {
        case .openAI, .anthropic, .google, .xAI, .groq, .deepSeek, .qwen, .moonshot, .cerebras:
            return true
        default:
            break
        }
        let idLower = id.lowercased()
        let nameLower = (name ?? "").lowercased()
        let descLower = (description ?? "").lowercased()
        let idName = idLower + " " + nameLower
        let excludedIDName = [
            "roleplay", "role-play", "uncensored", "nsfw", "erotic", "companion", "girlfriend", "boyfriend",
            "toolcall", "translate", "translator", "transcription", "embed", "rerank", "speech", "tts",
            "image", "video", "audio", "music", "lyrics", "guard", "safety", "clip", "detector", "gliner",
            "decider", "decision", "systemone", "redirect", "summary", "summarize",
        ]
        if excludedIDName.contains(where: { idName.contains($0) }) { return false }
        let excludedDescription = [
            "never generates text", "redirects to the latest", "roleplay", "role-playing", "uncensored", "nsfw",
            "erotic", "creative writing", "for storytelling", "companion", "content safety", "decision model",
        ]
        if excludedDescription.contains(where: { descLower.contains($0) }) { return false }
        if let size = parameterBillions(in: idName), size < 7 { return false }
        let codingSignals = [
            "coder", "coding", "code", "starcoder", "codestral", "devstral", "deepseek", "qwen", "qwq",
            "glm", "kimi", "claude", "gpt", "o1", "o3", "o4", "gemini", "gemma", "grok", "llama",
            "mistral", "magistral", "nemotron", "phi", "granite", "flint", "laguna", "minimax", "poolside",
            "command", "nova", "jamba", "hermes", "r1", "reason",
        ]
        if codingSignals.contains(where: { idName.contains($0) }) { return true }
        let codingDescription = [
            "code", "programm", "software", "developer", "engineer", "agentic", "reasoning", "math", "logic",
            "tool use", "function calling", "tool calling",
        ]
        return codingDescription.contains(where: { descLower.contains($0) })
    }

    private static func parameterBillions(in text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![a-z0-9])(\d+(?:\.\d+)?)\s*b(?![a-z0-9])"#, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var sizes: [Double] = []
        for match in regex.matches(in: text, range: range) {
            if let numberRange = Range(match.range(at: 1), in: text), let value = Double(text[numberRange]) {
                sizes.append(value)
            }
        }
        return sizes.max()
    }

    private static func isOpenRouterChatModel(_ item: [String: Any]) -> Bool {
        guard let id = item["id"] as? String else { return false }
        if id.lowercased().contains(":batch") { return false }
        guard looksLikeChatModel(id) else { return false }
        if let architecture = item["architecture"] as? [String: Any] {
            if let outputs = architecture["output_modalities"] as? [String], !outputs.contains("text") { return false }
            if let modality = architecture["modality"] as? String, !modality.contains("->text") { return false }
        }
        return true
    }

    // MARK: - Anthropic

    private static func fetchAnthropic(base: String, key: String, session: URLSession?) async throws -> [ProviderModel] {
        var models: [ProviderModel] = []
        var afterID: String?
        for _ in 0..<5 {
            guard var components = URLComponents(string: base + "/models") else {
                throw AgentError.configuration("Enter a valid base URL before loading models.")
            }
            var query = [URLQueryItem(name: "limit", value: "1000")]
            if let afterID { query.append(URLQueryItem(name: "after_id", value: afterID)) }
            components.queryItems = query
            guard let url = components.url else {
                throw AgentError.configuration("Enter a valid base URL before loading models.")
            }
            let data = try await anthropicGet(url, key: key, session: session)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AgentError.invalidResponse("Anthropic returned an unexpected models response.")
            }
            let raw = json["data"] as? [[String: Any]] ?? []
            for item in raw {
                if let lifecycle = item["lifecycle"] as? String, lifecycle.lowercased() == "retired" { continue }
                guard let id = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { continue }
                let name = (item["display_name"] as? String) ?? (item["name"] as? String)
                models.append(ProviderModel(id: id, name: name, category: classifyCategory(id: id, name: name, description: nil)))
            }
            if json["has_more"] as? Bool == true,
               let lastID = json["last_id"] as? String, !lastID.isEmpty, lastID != afterID {
                afterID = lastID
            } else {
                break
            }
        }
        return sortedUnique(models)
    }

    // MARK: - Google Gemini

    private static func fetchGoogle(base: String, key: String, session: URLSession?) async throws -> [ProviderModel] {
        var models: [ProviderModel] = []
        var pageToken: String?
        for _ in 0..<5 {
            guard var components = URLComponents(string: base + "/models") else {
                throw AgentError.configuration("Enter a valid base URL before loading models.")
            }
            var query = [URLQueryItem(name: "key", value: key), URLQueryItem(name: "pageSize", value: "1000")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            components.queryItems = query
            guard let url = components.url else {
                throw AgentError.configuration("Enter a valid base URL before loading models.")
            }
            let data = try await get(url, headers: [:], session: session)
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AgentError.invalidResponse("Google Gemini returned an unexpected models response.")
            }
            let raw = json["models"] as? [[String: Any]] ?? []
            for item in raw {
                if let methods = item["supportedGenerationMethods"] as? [String], !methods.contains("generateContent") { continue }
                guard let fullName = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !fullName.isEmpty else { continue }
                let id = fullName.hasPrefix("models/") ? String(fullName.dropFirst("models/".count)) : fullName
                guard looksLikeChatModel(id) else { continue }
                let name = (item["displayName"] as? String) ?? (item["description"] as? String)
                models.append(ProviderModel(id: id, name: name, category: classifyCategory(id: id, name: name, description: nil)))
            }
            if let next = json["nextPageToken"] as? String, !next.isEmpty, next != pageToken {
                pageToken = next
            } else {
                break
            }
        }
        return sortedUnique(models)
    }

    // MARK: - Helpers

    private static func freeInfo(for item: [String: Any], id: String, provider: AIProviderKind) -> Bool? {
        if provider.isExtendedGateway {
            let lower = id.lowercased()
            if lower.hasSuffix(":free") || lower.contains(":free:") || lower.hasSuffix("-free") || lower == "auto:free" { return true }
        }
        if provider.catalogModelsAreFree { return true }
        let lower = id.lowercased()
        if lower.hasSuffix(":free") || lower.contains(":free:") { return true }
        if let free = item["is_free"] as? Bool { return free }
        if let free = item["free"] as? Bool { return free }
        if let pricing = item["pricing"] as? [String: Any] {
            let numbers: [Double] = pricing.values.compactMap { value in
                if let double = value as? Double { return double }
                if let integer = value as? Int { return Double(integer) }
                if let string = value as? String { return Double(string) }
                return nil
            }
            if !numbers.isEmpty { return numbers.allSatisfy { $0 == 0 } }
        }
        // Zhipu AI (Z.ai) / SiliconFlow: identify free Flash / free-marked models
        // even when the provider omits pricing metadata.
        if provider == .zhipuAI && (lower.contains("flash") || lower.contains("free")) { return true }
        if provider == .siliconFlow && lower.contains("free") { return true }
        // OpenRouter publishes pricing for every model, including image models we
        // filter out; treat a missing pricing entry there as not free. Other
        // providers without pricing metadata return nil so Free models only is
        // unavailable with a helpful note (their models can still use the router).
        return provider == .openRouter ? false : nil
    }

    private static func looksLikeChatModel(_ id: String) -> Bool {
        let lower = id.lowercased()
        let excluded = [
            "embed", "whisper", "tts-", "-tts", "dall-e",
            "moderation", "transcribe", "realtime", "audio", "imagen", "veo-", "sora",
            "image", "video", "speech", "rerank", "guard", "safety", "retriever", "clip",
            "decider", "gliner", "bge", "sensevoice", "cosyvoice", "stable-diffusion", "flux", "kolors",
            "seedream", "cogview", "step-audio", "kimi-audio", "embedding", "asr-",
        ]
        if excluded.contains(where: { lower.contains($0) }) { return false }
        if lower.hasPrefix("davinci") || lower.hasPrefix("babbage") { return false }
        return true
    }

    private static func sortedUnique(_ models: [ProviderModel]) -> [ProviderModel] {
        var seen = Set<String>()
        var unique: [ProviderModel] = []
        for model in models where seen.insert(model.id).inserted {
            unique.append(model)
        }
        return unique.sorted { $0.id.localizedCaseInsensitiveCompare($1.id) == .orderedAscending }
    }

    /// Anthropic's established API authenticates with x-api-key; the current
    /// Models API reference also shows Authorization: Bearer. Try x-api-key
    /// first and fall back to Bearer when the API rejects that header.
    private static func anthropicGet(_ url: URL, key: String, session: URLSession?) async throws -> Data {
        let primary = ["x-api-key": key, "anthropic-version": "2023-06-01"]
        let (status, data) = try await rawGet(url, headers: primary, session: session)
        if (200..<300).contains(status) { return data }
        if [400, 401, 403].contains(status) {
            let bearer = ["Authorization": "Bearer \(key)", "anthropic-version": "2026-10-21"]
            let (fallbackStatus, fallbackData) = try await rawGet(url, headers: bearer, session: session)
            if (200..<300).contains(fallbackStatus) { return fallbackData }
            throw AgentError.http(errorMessage(from: fallbackData, status: fallbackStatus))
        }
        throw AgentError.http(errorMessage(from: data, status: status))
    }

    private static func rawGet(_ url: URL, headers: [String: String], session: URLSession?) async throws -> (Int, Data) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = AgentClient.shortRequestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        do {
            let (data, response) = try await (session ?? self.session).data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw AgentError.http("The provider returned an unexpected models response.")
            }
            return (http.statusCode, data)
        } catch let error as AgentError {
            throw error
        } catch {
            throw AgentError.http("Could not load models: \(error.localizedDescription)")
        }
    }

    private static func get(_ url: URL, headers: [String: String], session: URLSession?) async throws -> Data {
        let (status, data) = try await rawGet(url, headers: headers, session: session)
        guard (200..<300).contains(status) else {
            throw AgentError.http(errorMessage(from: data, status: status))
        }
        return data
    }

    private static func errorMessage(from data: Data, status: Int) -> String {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                return "Provider error (\(status)): \(message)"
            }
            if let error = json["error"] as? String { return "Provider error (\(status)): \(error)" }
            if let message = json["message"] as? String { return "Provider error (\(status)): \(message)" }
        }
        let raw = String(decoding: data.prefix(300), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "Provider returned HTTP \(status)." : "Provider returned HTTP \(status): \(raw)"
    }
}
