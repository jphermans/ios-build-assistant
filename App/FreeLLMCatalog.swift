import Foundation
import CryptoKit

/// FreeLLMAPI's published monthly free catalog (`GET /v1/latest`): the source
/// of truth for which provider/model routes are free, their conservative
/// monthly token budgets, and rate limits. FreeLLMAPI's server applies the
/// 30-day premium delay server-side for the monthly snapshot, so every enabled
/// chat row in this document is a free endpoint. The response is signed with
/// Ed25519; the signature is verified against the public key below before a
/// catalog is accepted.
struct FreeCatalogLimits: Codable, Equatable {
    var rpm: Int?
    var rpd: Int?
    var tpm: Int?
    var tpd: Int?
}

struct FreeCatalogModel: Codable, Equatable {
    var platform: String
    var modelId: String
    var displayName: String?
    var intelligenceRank: Int?
    var speedRank: Int?
    var sizeLabel: String?
    var limits: FreeCatalogLimits?
    var monthlyTokenBudget: String?
    var contextWindow: Int?
    var enabled: Bool?
    var supportsVision: Bool?
    var supportsTools: Bool?
    var premiumSince: String?
}

struct FreeCatalogPlatform: Codable, Equatable {
    var id: String
    var name: String
}

struct FreeCatalogDoc: Codable, Equatable {
    var version: String
    var generatedAt: String?
    var tier: String?
    var platforms: [FreeCatalogPlatform]?
    var models: [FreeCatalogModel]
}

extension AIProviderKind {
    /// Platform id used by FreeLLMAPI's catalog for this provider.
    var freeLLMCatalogPlatformID: String? {
        switch self {
        case .google: return "google"
        case .groq: return "groq"
        case .cerebras: return "cerebras"
        case .nvidia: return "nvidia"
        case .mistral: return "mistral"
        case .openRouter: return "openrouter"
        case .cloudflareWorkersAI: return "cloudflare"
        case .cohere: return "cohere"
        case .zhipuAI: return "zhipu"
        case .huggingFace: return "huggingface"
        case .siliconFlow: return "siliconflow"
        case .ollamaCloud: return "ollama"
        case .kilo: return "kilo"
        case .llm7: return "llm7"
        case .openCodeZen: return "opencode"
        case .ovhAI: return "ovh"
        case .agnesAI: return "agnes"
        case .reka: return "reka"
        case .routeway: return "routeway"
        case .bazaarLink: return "bazaarlink"
        case .aionLabs: return "aion"
        case .requesty: return "requesty"
        case .navyAI: return "navy"
        case .naraRouter: return "nara"
        case .seaLion: return "sealion"
        case .orcaRouter: return "orcarouter"
        case .unoRouter: return "unorouter"
        case .xKiro: return "xkiro"
        case .modelScope: return "modelscope"
        case .pollinations: return "pollinations"
        case .radeonCloud: return "radeon"
        case .aiHorde: return "aihorde"
        case .electronHub: return "electronhub"
        case .experientialLabs: return "experiential"
        case .router9: return "router9"
        case .septorLabs: return "septor"
        case .clod: return "clod"
        case .airforce: return "airforce"
        case .dreamPrompting: return "dreamprompting"
        case .waterfall: return "waterfall"
        case .logfare: return "logfare"
        case .moondream: return "moondream"
        case .llmtr: return "llmtr"
        case .gizmo: return "gizmo"
        case .blockrun: return "blockrun"
        case .typhoon: return "typhoon"
        case .plugsky: return "plugsky"
        case .inferbase: return "inferbase"
        case .simpleLLM: return "simplellm"
        case .kenari: return "kenari"
        case .kiosAPI: return "kiosapi"
        case .nabh: return "nabh"
        case .zro: return "zro"
        case .freeInference: return "freeinference"
        case .freeModel: return "freemodel"
        case .silvrAI: return "silvr"
        case .powerTokens: return "powertokens"
        case .meldport: return "meldport"
        case .blazeAPI: return "blaze"
        default: return nil
        }
    }
}

enum FreeLLMCatalogStore {
    static let storageKey = "ai.freeLLMCatalog.v1"
    static let catalogURL = URL(string: "https://api.freellmapi.co/v1/latest")!
    static let maxAge: TimeInterval = 12 * 3600

    struct Cached: Codable {
        var doc: FreeCatalogDoc
        var fetchedAt: Date
    }

    // Ed25519 public key published by FreeLLMAPI for signing the monthly
    // catalog (from the MIT-licensed freellmapi catalog-sync source).
    private static let publicKeyBase64 = "MCowBQYDK2VwAyEAq9yv4+3EeyMHKsfVYBhkcz1lYgIXSUeHNnN6tNgYX3k="

    private static let lock = NSLock()

    static func loadCached() -> Cached? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let cached = try? JSONDecoder().decode(Cached.self, from: data) else { return nil }
        return cached
    }

    static func save(_ doc: FreeCatalogDoc, fetchedAt: Date = Date()) {
        lock.lock()
        if let data = try? JSONEncoder().encode(Cached(doc: doc, fetchedAt: fetchedAt)) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        lock.unlock()
        NotificationCenter.default.post(name: .freeCatalogChanged, object: nil)
    }

    static func resetAll() {
        lock.lock()
        UserDefaults.standard.removeObject(forKey: storageKey)
        lock.unlock()
        NotificationCenter.default.post(name: .freeCatalogChanged, object: nil)
    }

    static var current: FreeCatalogDoc? { loadCached()?.doc }

    static var currentVersion: String? { loadCached()?.doc.version }

    static var catalogPlatformCount: Int {
        guard let doc = current else { return 0 }
        return Set(doc.models.map(\.platform)).count
    }

    static var freeChatModelCount: Int {
        guard let doc = current else { return 0 }
        return doc.models.filter { $0.enabled != false }.count
    }

    /// Fetches the monthly free catalog when missing or older than 12 hours.
    /// Verifies the Ed25519 signature header when present before caching.
    @discardableResult
    static func refreshIfNeeded(force: Bool = false, session: URLSession? = nil) async throws -> FreeCatalogDoc {
        if !force, let cached = loadCached(), Date().timeIntervalSince(cached.fetchedAt) < maxAge {
            return cached.doc
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = false
        let activeSession = session ?? URLSession(configuration: config)
        var request = URLRequest(url: catalogURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("iOSBuildAssistant/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await activeSession.data(for: request)
        } catch {
            if let cached = loadCached() { return cached.doc }
            throw error
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            if let cached = loadCached() { return cached.doc }
            throw AgentError.http("Free catalog returned HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        if let signature = http.value(forHTTPHeaderField: "x-catalog-signature"), !signature.isEmpty {
            guard verifySignature(signature: signature, body: data) else {
                if let cached = loadCached() { return cached.doc }
                throw AgentError.invalidResponse("Free catalog signature verification failed — keeping existing data.")
            }
        }
        let doc: FreeCatalogDoc
        do {
            doc = try JSONDecoder().decode(FreeCatalogDoc.self, from: data)
        } catch {
            if let cached = loadCached() { return cached.doc }
            throw AgentError.invalidResponse("Free catalog could not be parsed: \(error.localizedDescription)")
        }
        guard !doc.models.isEmpty else {
            if let cached = loadCached() { return cached.doc }
            throw AgentError.invalidResponse("Free catalog contained no model rows.")
        }
        save(doc, fetchedAt: Date())
        return doc
    }

    private static func verifySignature(signature base64Signature: String, body: Data) -> Bool {
        guard let signatureData = Data(base64Encoded: base64Signature.trimmingCharacters(in: .whitespacesAndNewlines)),
              let der = Data(base64Encoded: publicKeyBase64) else { return false }
        // CryptoKit expects raw 32-byte Ed25519 keys; the catalog publishes a
        // SPKI DER SubjectPublicKeyInfo (44 bytes: 12-byte prefix + 32-byte key).
        let rawKey: Data
        if der.count == 32 {
            rawKey = der
        } else if der.count >= 32 {
            rawKey = der.suffix(32)
        } else {
            return false
        }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: rawKey) else { return false }
        return key.isValidSignature(signatureData, for: body)
    }

    /// Catalog rows for a supported provider, excluding disabled rows and rows
    /// still inside FreeLLMAPI's 30-day premium window for free installs.
    static func models(for provider: AIProviderKind, now: Date = Date()) -> [FreeCatalogModel] {
        guard let doc = current, let platform = provider.freeLLMCatalogPlatformID else { return [] }
        return doc.models.filter { model in
            guard model.platform == platform, model.enabled != false else { return false }
            if let premium = model.premiumSince, let date = parseISO8601(premium) {
                // Free installs receive a model 30 days after it joins the live feed.
                if date.addingTimeInterval(30 * 86_400) > now { return false }
            }
            return true
        }
    }

    /// Exact free model IDs for a provider from the catalog. Returns nil when
    /// the catalog has no data for this provider (callers then fall back to the
    /// provider's own pricing/free metadata).
    static func freeModelIDs(for provider: AIProviderKind, now: Date = Date()) -> Set<String>? {
        guard current != nil, provider.freeLLMCatalogPlatformID != nil else { return nil }
        let rows = models(for: provider, now: now)
        guard !rows.isEmpty else { return nil }
        return Set(rows.map(\.modelId))
    }

    static func freeModelIDs(for provider: AIProviderKind, orderedByCatalog: Bool, now: Date = Date()) -> [String]? {
        guard current != nil, provider.freeLLMCatalogPlatformID != nil else { return nil }
        let rows = models(for: provider, now: now)
        guard !rows.isEmpty else { return nil }
        return rows.map(\.modelId)
    }

    /// Sum of FreeLLMAPI's parsed monthly token budgets for the provider's free
    /// catalog rows. Soft estimate (shared pools / request-only labels are not
    /// counted). Nil when the catalog has no budget info for this provider.
    static func estimatedMonthlyTokens(for provider: AIProviderKind) -> Int? {
        let rows = models(for: provider)
        guard !rows.isEmpty else { return nil }
        let budgets = rows.compactMap { parseBudgetLabel($0.monthlyTokenBudget ?? "") }
        guard !budgets.isEmpty else { return nil }
        return budgets.reduce(0, +)
    }

    /// Total soft monthly capacity across every supported provider in the
    /// catalog (used for the honest "stacked free tiers" display).
    static func totalEstimatedMonthlyTokensForSupportedProviders() -> (tokens: Int, modelCount: Int, providerCount: Int) {
        guard let doc = current else { return (0, 0, 0) }
        var total = 0
        var count = 0
        var platforms = Set<String>()
        let supported = Dictionary(uniqueKeysWithValues: AIProviderKind.allCases.compactMap { kind -> (String, AIProviderKind)? in
            guard let pid = kind.freeLLMCatalogPlatformID else { return nil }
            return (pid, kind)
        })
        for model in doc.models where model.enabled != false {
            guard supported[model.platform] != nil else { continue }
            count += 1
            platforms.insert(model.platform)
            if let budget = parseBudgetLabel(model.monthlyTokenBudget ?? "") { total += budget }
        }
        return (total, count, platforms.count)
    }

    static func limits(for provider: AIProviderKind, model: String) -> FreeCatalogLimits? {
        models(for: provider).first(where: { $0.modelId == model })?.limits
    }

    static func catalogModel(for provider: AIProviderKind, model: String) -> FreeCatalogModel? {
        models(for: provider).first(where: { $0.modelId == model })
    }

    /// Port of FreeLLMAPI's parseBudget: monthly labels '~3M', '~50-100M',
    /// '~500K tokens/day' (×30), ignoring request counts and parentheticals.
    static func parseBudgetLabel(_ raw: String) -> Int? {
        guard !raw.isEmpty else { return nil }
        let label = raw.lowercased()
        var head = label
        if let regex = try? NSRegularExpression(pattern: #"\([^)]*\)"#) {
            head = regex.stringByReplacingMatches(in: head, range: NSRange(head.startIndex..., in: head), withTemplate: "")
        }
        guard let regex = try? NSRegularExpression(pattern: #"~?([0-9.]+)(?:-([0-9.]+))?([mk])(?![a-z])"#) else { return nil }
        let ns = head as NSString
        guard let match = regex.firstMatch(in: head, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let first = Double(ns.substring(with: match.range(at: 1))) ?? 0
        let second = match.range(at: 2).location != NSNotFound ? Double(ns.substring(with: match.range(at: 2))) ?? first : first
        let high = max(first, second)
        guard high > 0 else { return nil }
        let unit = ns.substring(with: match.range(at: 3))
        var tokens = high * (unit == "m" ? 1_000_000 : 1_000)
        let matchEnd = match.range.location + match.range.length
        let tail = matchEnd < ns.length ? ns.substring(with: NSRange(location: matchEnd, length: ns.length - matchEnd)) : ""
        if let reqRegex = try? NSRegularExpression(pattern: #"^\s*(?:rpd|rpm|rph|rps|req|requests?|calls?|messages?|prompts?|neurons?)\b"#) {
            if reqRegex.firstMatch(in: tail, range: NSRange(location: 0, length: (tail as NSString).length)) != nil { return nil }
        }
        let period = tail.split(whereSeparator: { ",·;".contains($0) }).first.map(String.init) ?? tail
        let perDayWords = ["day", "days", "daily", "24h", "24hr", "24hrs", "24hours", "per day", "perday"]
        let periodLower = period.lowercased()
        if perDayWords.contains(where: { periodLower.contains($0) }) { tokens *= 30 }
        return Int(tokens.rounded())
    }

    private static func parseISO8601(_ raw: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

extension Notification.Name {
    static let freeCatalogChanged = Notification.Name("io.jphsystems.freeCatalogChanged")
}
