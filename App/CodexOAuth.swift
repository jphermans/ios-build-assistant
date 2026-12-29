import Foundation

struct CodexOAuthMeta: Codable, Equatable {
    var accountID: String = ""
    var email: String = ""
    var planType: String = ""
    var lastRefresh: Date?
    var signedInAt: Date?
}

struct CodexOAuthStatus: Equatable {
    let connected: Bool
    let reconnectRequired: Bool
    let email: String
    let planType: String
    let accountID: String
    let accessExpiresAt: Date?

    var summary: String {
        if connected {
            let who = email.isEmpty ? (accountID.isEmpty ? "ChatGPT account" : "account ending \(accountID.suffix(6))") : email
            let plan = planType.isEmpty ? "" : " · \(planType.capitalized) plan"
            return "Signed in with ChatGPT subscription: \(who)\(plan)."
        }
        if reconnectRequired { return "Codex ChatGPT session expired — sign in again." }
        return "Not signed in with a ChatGPT subscription."
    }
}

struct CodexDeviceLogin: Equatable {
    let deviceAuthID: String
    let userCode: String
    let verificationURL: URL
    let interval: TimeInterval
    let expiresAt: Date
}

enum CodexLoginPoll: Equatable {
    case pending
    case completed(accountID: String)
}

/// ChatGPT-subscription Codex OAuth setup modeled on Agent Zero's Codex OAuth
/// provider (device-code login + Codex Responses API). Tokens are stored only
/// in the protected SQLite tokens table (owner-only 0600 settings.sqlite3);
/// no auth.json file is written by this app.
enum CodexOAuth {
    static let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    static let issuer = "https://auth.openai.com"
    static let tokenURL = URL(string: "https://auth.openai.com/oauth/token")!
    static let upstreamBase = "https://chatgpt.com/backend-api/codex"
    static let defaultModel = "gpt-5.5"
    static let originator = "codex_cli_rs"
    static let accessMargin: TimeInterval = 5 * 60
    static let refreshInterval: TimeInterval = 55 * 60

    static let accessAccount = "codex.oauth.access_token"
    static let refreshAccount = "codex.oauth.refresh_token"
    static let idAccount = "codex.oauth.id_token"
    static let metaKey = "codex.oauth.meta.v1"
    static let installationKey = "codex.oauth.installation_id"

    static let reconnectMessage = "Your Codex ChatGPT session has expired or was revoked. Open AI Settings → Codex CLI (local) and sign in with ChatGPT again."

    // MARK: - Stored state

    static func storedMeta() -> CodexOAuthMeta {
        guard let data = SettingsDatabase.data(forKey: metaKey), let value = try? JSONDecoder().decode(CodexOAuthMeta.self, from: data) else { return CodexOAuthMeta() }
        return value
    }

    private static func saveMeta(_ meta: CodexOAuthMeta) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(meta) { SettingsDatabase.set(data, forKey: metaKey) }
    }

    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d
    }

    static func isConnected() -> Bool {
        let access = (AITokenStore.read(account: accessAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let refresh = (AITokenStore.read(account: refreshAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !access.isEmpty && !refresh.isEmpty
    }

    static func status() -> CodexOAuthStatus {
        let access = (AITokenStore.read(account: accessAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let refresh = (AITokenStore.read(account: refreshAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let idToken = (AITokenStore.read(account: idAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let meta = storedMeta()
        let claims = parseJWT(idToken)
        let accessClaims = parseJWT(access)
        let exp = accessClaims["exp"] as? Double ?? (accessClaims["exp"] as? Int).map(Double.init)
        let auth = claims["https://api.openai.com/auth"] as? [String: Any]
        let profile = claims["https://api.openai.com/profile"] as? [String: Any]
        let email = (claims["email"] as? String) ?? (profile?["email"] as? String) ?? meta.email
        let plan = (auth?["chatgpt_plan_type"] as? String) ?? meta.planType
        let account = (auth?["chatgpt_account_id"] as? String) ?? meta.accountID
        let reconnect = SettingsDatabase.bool(forKey: "codex.oauth.reconnect_required.v1", default: false) || (!access.isEmpty && !refresh.isEmpty && false)
        return CodexOAuthStatus(
            connected: !access.isEmpty && !refresh.isEmpty,
            reconnectRequired: reconnect,
            email: email,
            planType: plan,
            accountID: account,
            accessExpiresAt: exp.map { Date(timeIntervalSince1970: $0) }
        )
    }

    static func disconnect() {
        AITokenStore.delete(account: accessAccount)
        AITokenStore.delete(account: refreshAccount)
        AITokenStore.delete(account: idAccount)
        SettingsDatabase.remove(forKey: metaKey)
        SettingsDatabase.remove(forKey: "codex.oauth.reconnect_required.v1")
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
    }

    private static func saveTokens(access: String, refresh: String, id: String, existingRefresh: String? = nil) {
        let refreshValue = refresh.isEmpty ? (existingRefresh ?? "") : refresh
        AITokenStore.save(access, account: accessAccount)
        AITokenStore.save(refreshValue, account: refreshAccount)
        if !id.isEmpty { AITokenStore.save(id, account: idAccount) }
        var meta = storedMeta()
        let claims = parseJWT(id)
        let auth = claims["https://api.openai.com/auth"] as? [String: Any]
        let profile = claims["https://api.openai.com/profile"] as? [String: Any]
        if let account = auth?["chatgpt_account_id"] as? String, !account.isEmpty { meta.accountID = account }
        if let plan = auth?["chatgpt_plan_type"] as? String, !plan.isEmpty { meta.planType = plan }
        if let email = (claims["email"] as? String) ?? (profile?["email"] as? String), !email.isEmpty { meta.email = email }
        meta.lastRefresh = Date()
        if meta.signedInAt == nil { meta.signedInAt = Date() }
        saveMeta(meta)
        SettingsDatabase.remove(forKey: "codex.oauth.reconnect_required.v1")
    }

    // MARK: - JWT helpers

    static func parseJWT(_ token: String) -> [String: Any] {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var payload = String(parts[1])
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    static func deriveAccountID(fromIDToken idToken: String) -> String {
        let claims = parseJWT(idToken)
        let auth = claims["https://api.openai.com/auth"] as? [String: Any]
        return (auth?["chatgpt_account_id"] as? String) ?? ""
    }

    // MARK: - Device code login

    static func startDeviceLogin(session: URLSession = .shared) async throws -> CodexDeviceLogin {
        var request = URLRequest(url: URL(string: "\(issuer)/api/accounts/deviceauth/usercode")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["client_id": clientID])
        let (data, response) = try await session.data(for: request)
        try ensureOK(data: data, response: response, prefix: "Could not start Codex sign-in")
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let deviceAuthID = (payload["device_auth_id"] as? String) ?? (payload["deviceAuthId"] as? String),
              let userCode = (payload["user_code"] as? String) ?? (payload["usercode"] as? String), !deviceAuthID.isEmpty, !userCode.isEmpty else {
            throw AgentError.invalidResponse("Codex device authorization response did not include a code.")
        }
        let interval = max(1, (payload["interval"] as? Double) ?? Double(payload["interval"] as? Int ?? 5))
        let expiresIn = ((payload["expires_at"] as? Double) ?? Double(payload["expires_at"] as? Int ?? 0))
        let expiresAt = expiresIn > 0 ? Date(timeIntervalSince1970: expiresIn) : Date().addingTimeInterval(15 * 60)
        return CodexDeviceLogin(deviceAuthID: deviceAuthID, userCode: userCode, verificationURL: URL(string: "\(issuer)/codex/device")!, interval: interval, expiresAt: expiresAt)
    }

    static func pollDeviceLogin(_ login: CodexDeviceLogin, session: URLSession = .shared) async throws -> CodexLoginPoll {
        var request = URLRequest(url: URL(string: "\(issuer)/api/accounts/deviceauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["device_auth_id": login.deviceAuthID, "user_code": login.userCode])
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AgentError.http("Invalid response while signing in to Codex.") }
        if http.statusCode == 403 || http.statusCode == 404 { return .pending }
        try ensureOK(data: data, response: response, prefix: "Codex sign-in failed")
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = payload["authorization_code"] as? String, let verifier = payload["code_verifier"] as? String, !code.isEmpty, !verifier.isEmpty else {
            return .pending
        }
        let tokens = try await exchangeCode(code: code, redirectURI: "\(issuer)/deviceauth/callback", verifier: verifier, session: session)
        let accountID = deriveAccountID(fromIDToken: tokens.id)
        guard !accountID.isEmpty else { throw AgentError.invalidResponse("Codex sign-in did not return a ChatGPT account id.") }
        saveTokens(access: tokens.access, refresh: tokens.refresh, id: tokens.id)
        return .completed(accountID: accountID)
    }

    private static func exchangeCode(code: String, redirectURI: String, verifier: String, session: URLSession) async throws -> (id: String, access: String, refresh: String) {
        let body = formBody(["grant_type": "authorization_code", "code": code, "redirect_uri": redirectURI, "client_id": clientID, "code_verifier": verifier])
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        try ensureOK(data: data, response: response, prefix: "Codex token exchange failed")
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = payload["access_token"] as? String, let refresh = payload["refresh_token"] as? String,
              let id = payload["id_token"] as? String, !access.isEmpty, !refresh.isEmpty, !id.isEmpty else {
            throw AgentError.invalidResponse("Codex token response was missing tokens.")
        }
        return (id, access, refresh)
    }

    // MARK: - Token refresh

    private static func shouldRefresh(access: String, meta: CodexOAuthMeta) -> Bool {
        if access.isEmpty { return true }
        let claims = parseJWT(access)
        if let exp = claims["exp"] as? Double, Date(timeIntervalSince1970: exp) <= Date().addingTimeInterval(accessMargin) { return true }
        if let last = meta.lastRefresh, Date().timeIntervalSince(last) >= refreshInterval { return true }
        return false
    }

    private static func refreshTokens(refreshToken: String, session: URLSession = .shared) async throws -> (id: String, access: String, refresh: String) {
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("iOSBuildAssistant", forHTTPHeaderField: "User-Agent")
        request.httpBody = formBody(["client_id": clientID, "grant_type": "refresh_token", "refresh_token": refreshToken])
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            let lower = text.lowercased()
            if lower.contains("invalid_grant") || lower.contains("refresh_token") || http.statusCode == 401 {
                SettingsDatabase.set(true, forKey: "codex.oauth.reconnect_required.v1")
                throw AgentError.configuration(reconnectMessage)
            }
            throw AgentError.http("Codex token refresh failed (\(http.statusCode)): \(text.prefix(400))")
        }
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = payload["access_token"] as? String, !access.isEmpty else {
            throw AgentError.invalidResponse("Codex token refresh returned no access token.")
        }
        return ((payload["id_token"] as? String) ?? "", access, (payload["refresh_token"] as? String) ?? refreshToken)
    }

    private static func validAccessToken(forceRefresh: Bool = false, session: URLSession = .shared) async throws -> (access: String, accountID: String) {
        var access = (AITokenStore.read(account: accessAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var refresh = (AITokenStore.read(account: refreshAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var id = (AITokenStore.read(account: idAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !access.isEmpty, !refresh.isEmpty else {
            throw AgentError.configuration("Not signed in with a ChatGPT subscription. In AI Settings → Codex CLI (local), press Sign in with ChatGPT, or use the Codex CLI login / optional API key.")
        }
        if SettingsDatabase.bool(forKey: "codex.oauth.reconnect_required.v1", default: false) {
            throw AgentError.configuration(reconnectMessage)
        }
        var meta = storedMeta()
        if forceRefresh || shouldRefresh(access: access, meta: meta) {
            let refreshed = try await refreshTokens(refreshToken: refresh, session: session)
            if !refreshed.id.isEmpty { id = refreshed.id }
            access = refreshed.access
            refresh = refreshed.refresh
            saveTokens(access: access, refresh: refresh, id: id, existingRefresh: refresh)
            meta = storedMeta()
        }
        var accountID = meta.accountID.isEmpty ? deriveAccountID(fromIDToken: id) : meta.accountID
        if accountID.isEmpty {
            let claims = parseJWT(access)
            if let auth = claims["https://api.openai.com/auth"] as? [String: Any], let v = auth["chatgpt_account_id"] as? String { accountID = v }
        }
        guard !accountID.isEmpty else { throw AgentError.configuration("Codex ChatGPT account id was not found. Sign in again.") }
        if meta.accountID.isEmpty { meta.accountID = accountID; saveMeta(meta) }
        return (access, accountID)
    }

    // MARK: - Models

    static func fetchModels(session: URLSession = .shared) async throws -> [String] {
        let auth = try await validAccessToken(session: session)
        var components = URLComponents(string: "\(upstreamBase)/models")
        // The Codex models endpoint requires client_version (Agent Zero/a0lite pass
        // the codex CLI version or the a0lite default 1.0.0). Never omit it.
        components?.queryItems = [URLQueryItem(name: "client_version", value: modelsClientVersion())]
        var request = URLRequest(url: components?.url ?? URL(string: "\(upstreamBase)/models")!)
        request.httpMethod = "GET"
        applyHeaders(&request, access: auth.access, accountID: auth.accountID, sessionID: "iosba-models", threadID: "iosba-models")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            let retryAuth = try await validAccessToken(forceRefresh: true, session: session)
            applyHeaders(&request, access: retryAuth.access, accountID: retryAuth.accountID, sessionID: "iosba-models", threadID: "iosba-models")
            let (retryData, retryResponse) = try await session.data(for: request)
            try ensureOK(data: retryData, response: retryResponse, prefix: "Could not load Codex models")
            return try parseModels(retryData)
        }
        try ensureOK(data: data, response: response, prefix: "Could not load Codex models")
        return try parseModels(data)
    }

    static func modelsClientVersion() -> String {
        codexCLIVersionNumber() ?? "1.0.0"
    }

    /// Chooses the newest available GPT model from the live Codex catalog,
    /// skipping auxiliary (auto-review/reserve) entries. Used when the model
    /// field is empty so Codex never requests a model that is not offered.
    /// Codex's auxiliary models (auto-review/reserve) are not general code
    /// generation models. Treat them like an empty selection so the app uses
    /// the Codex default/automatic model instead.
    static func isAuxiliaryGenerationModel(_ id: String) -> Bool {
        let lower = id.lowercased()
        return lower.contains("review") || lower.contains("reserve")
    }

    static func generationModelID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "default" || trimmed.lowercased() == "codex default" { return "" }
        if isAuxiliaryGenerationModel(trimmed) { return "" }
        return trimmed
    }

    static func automaticModel(from ids: [String]) -> String? {
        let candidates = ids.filter { id in
            let lower = id.lowercased()
            return lower.hasPrefix("gpt-") && !lower.contains("review") && !lower.contains("reserve") && !lower.contains("preview") && !lower.contains("experimental") && !lower.contains("snapshot")
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return candidates.last
    }

    static func parseModels(_ data: Data) throws -> [String] {
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AgentError.invalidResponse("Codex returned a malformed models response.") }
        let raw = (payload["models"] as? [Any]) ?? (payload["data"] as? [Any]) ?? []
        var slugs: [String] = []
        for item in raw {
            var slug = ""
            if let dict = item as? [String: Any] { slug = (dict["slug"] as? String) ?? (dict["id"] as? String) ?? "" }
            else if let text = item as? String { slug = text }
            if !slug.isEmpty, !slugs.contains(slug) { slugs.append(slug) }
        }
        guard !slugs.isEmpty else { throw AgentError.invalidResponse("Codex returned an empty models list.") }
        return slugs.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    private static func codexCLIVersionNumber() -> String? {
        guard let version = CodexCLI.status().version else { return nil }
        let regex = try? NSRegularExpression(pattern: #"(\d+\.\d+\.\d+)"#)
        let range = NSRange(version.startIndex..<version.endIndex, in: version)
        guard let match = regex?.firstMatch(in: version, range: range), let r = Range(match.range(at: 1), in: version) else { return nil }
        return String(version[r])
    }

    // MARK: - Responses API completion

    /// Responses API request body matching a0lite's Codex provider:
    /// - non-system messages use content-part arrays (input_text / output_text)
    /// - the system prompt is a developer input item (not `instructions`)
    /// - reasoning summary auto + encrypted reasoning include, store false,
    ///   stream true, client_metadata with session/thread/installation ids.
    static func codexRequestBody(
        messages: [AgentMessage],
        modelName: String,
        requestID: String,
        installation: String,
        tools: [AgentToolSpec] = []
    ) -> [String: Any] {
        let systemText = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n\n")
        var input: [[String: Any]] = []
        for message in messages where message.role != .system {
            switch message.role {
            case .user:
                input.append(["role": "user", "content": [["type": "input_text", "text": message.content]]])
            case .assistant:
                if !message.content.isEmpty {
                    input.append(["role": "assistant", "content": [["type": "output_text", "text": message.content]]])
                }
                for call in message.toolCalls {
                    input.append(["type": "function_call", "call_id": call.id, "name": call.name, "arguments": call.arguments])
                }
            case .tool:
                input.append(["type": "function_call_output", "call_id": message.toolCallID ?? "", "output": message.content])
            case .system:
                break
            }
        }
        if !systemText.isEmpty {
            input.insert(["role": "developer", "content": systemText], at: 0)
        }
        var body: [String: Any] = [
            "model": modelName,
            "input": input,
            "stream": true,
            "store": false,
            "reasoning": ["effort": "high", "summary": "auto"],
            "text": ["verbosity": "medium"],
            "include": ["reasoning.encrypted_content"],
            "prompt_cache_key": requestID,
            "client_metadata": [
                "x-codex-installation-id": installation,
                "session_id": requestID,
                "thread_id": requestID,
                "x-codex-window-id": "ios-build-assistant",
            ],
        ]
        if !tools.isEmpty {
            body["tools"] = tools.map { spec -> [String: Any] in
                [
                    "type": "function",
                    "name": spec.name,
                    "description": spec.description,
                    "parameters": spec.parameters,
                    "strict": false,
                ]
            }
            body["tool_choice"] = "auto"
            body["parallel_tool_calls"] = true
        }
        return body
    }

    struct ParsedCodexEvent: Equatable {
        var type: String
        var delta: String?
        var completedText: String?
        var error: String?
        var itemID: String?
        var callID: String?
        var functionName: String?
        var argumentsDelta: String?
        var argumentsDone: String?
        var functionCall: AgentToolCall?
        var functionCalls: [AgentToolCall] = []

        init(
            type: String,
            delta: String? = nil,
            completedText: String? = nil,
            error: String? = nil,
            itemID: String? = nil,
            callID: String? = nil,
            functionName: String? = nil,
            argumentsDelta: String? = nil,
            argumentsDone: String? = nil,
            functionCall: AgentToolCall? = nil,
            functionCalls: [AgentToolCall] = []
        ) {
            self.type = type
            self.delta = delta
            self.completedText = completedText
            self.error = error
            self.itemID = itemID
            self.callID = callID
            self.functionName = functionName
            self.argumentsDelta = argumentsDelta
            self.argumentsDone = argumentsDone
            self.functionCall = functionCall
            self.functionCalls = functionCalls
        }
    }

    private static func parseFunctionCallItem(_ item: [String: Any]) -> AgentToolCall? {
        guard (item["type"] as? String) == "function_call" else { return nil }
        let name = (item["name"] as? String) ?? ""
        guard !name.isEmpty else { return nil }
        let callID = (item["call_id"] as? String) ?? (item["id"] as? String) ?? "call-\(UUID().uuidString.lowercased())"
        let arguments: String
        if let raw = item["arguments"] as? String {
            arguments = raw.isEmpty ? "{}" : raw
        } else if let object = item["arguments"], JSONSerialization.isValidJSONObject(object),
                  let data = try? JSONSerialization.data(withJSONObject: object),
                  let text = String(data: data, encoding: .utf8) {
            arguments = text.isEmpty ? "{}" : text
        } else {
            arguments = "{}"
        }
        return AgentToolCall(id: callID, name: name, arguments: arguments)
    }

    /// Parses one SSE data JSON object from the Codex Responses stream.
    static func parseCodexEvent(jsonText: String, fallbackType: String) -> ParsedCodexEvent? {
        guard let data = jsonText.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let type = (event["type"] as? String) ?? fallbackType
        if type == "error" {
            var message = "Codex stream error"
            if let error = event["error"] as? [String: Any], let m = error["message"] as? String { message = m }
            else if let error = event["error"] as? String, !error.isEmpty { message = error }
            else if let m = event["message"] as? String { message = m }
            return ParsedCodexEvent(type: type, error: message)
        }
        var delta: String?
        if type == "response.output_text.delta" || type == "response.text.delta" {
            delta = (event["delta"] as? String) ?? (event["text"] as? String)
        } else if type == "response.output_text.done", let text = event["text"] as? String {
            delta = text
        }
        var itemID: String?
        var callID: String?
        var functionName: String?
        var argumentsDelta: String?
        var argumentsDone: String?
        var functionCall: AgentToolCall?
        var functionCalls: [AgentToolCall] = []
        var completedText: String?

        switch type {
        case "response.output_item.added":
            if let item = event["item"] as? [String: Any], (item["type"] as? String) == "function_call" {
                itemID = (item["id"] as? String) ?? (event["item_id"] as? String)
                callID = item["call_id"] as? String
                functionName = item["name"] as? String
                if let initial = item["arguments"] as? String, !initial.isEmpty { argumentsDone = initial }
            }
        case "response.function_call_arguments.delta":
            itemID = (event["item_id"] as? String) ?? (event["call_id"] as? String)
            callID = event["call_id"] as? String
            functionName = event["name"] as? String
            argumentsDelta = event["delta"] as? String
        case "response.function_call_arguments.done":
            itemID = (event["item_id"] as? String) ?? (event["call_id"] as? String)
            callID = event["call_id"] as? String
            functionName = event["name"] as? String
            argumentsDone = (event["arguments"] as? String) ?? (event["delta"] as? String)
        case "response.output_item.done":
            if let item = event["item"] as? [String: Any], let call = parseFunctionCallItem(item) {
                itemID = (item["id"] as? String) ?? (event["item_id"] as? String)
                callID = call.id
                functionName = call.name
                argumentsDone = call.arguments
                functionCall = call
            }
        case "response.completed", "response.failed", "response.incomplete":
            if let resp = event["response"] as? [String: Any], let output = resp["output"] as? [[String: Any]] {
                var chunks: [String] = []
                for item in output {
                    if (item["type"] as? String) == "message", let content = item["content"] as? [[String: Any]] {
                        for part in content where (part["type"] as? String) == "output_text" {
                            if let text = part["text"] as? String { chunks.append(text) }
                        }
                    }
                    if let call = parseFunctionCallItem(item) { functionCalls.append(call) }
                }
                let joined = chunks.joined()
                if !joined.isEmpty { completedText = joined }
            }
        default:
            break
        }

        if type == "response.completed" || type == "response.failed" || type == "response.incomplete",
           let resp = event["response"] as? [String: Any],
           let text = resp["output_text"] as? String, completedText == nil {
            completedText = text
        }
        var streamError: String?
        if let resp = event["response"] as? [String: Any], let error = resp["error"] as? [String: Any], let msg = error["message"] as? String, !msg.isEmpty {
            streamError = msg
        }
        return ParsedCodexEvent(
            type: type,
            delta: delta,
            completedText: completedText,
            error: streamError,
            itemID: itemID,
            callID: callID,
            functionName: functionName,
            argumentsDelta: argumentsDelta,
            argumentsDone: argumentsDone,
            functionCall: functionCall,
            functionCalls: functionCalls
        )
    }

    static func complete(messages: [AgentMessage], model: String, onOutput: (@MainActor (String) -> Void)? = nil, session: URLSession? = nil) async throws -> String {
        let completion = try await completeWithTools(messages: messages, model: model, tools: [], onOutput: onOutput, session: session)
        return completion.text
    }

    /// Native Responses API tool-calling path for Codex OAuth. Falls back to
    /// the text protocol in CodingAgent when the backend rejects tool schemas.
    static func completeWithTools(
        messages: [AgentMessage],
        model: String,
        tools: [AgentToolSpec],
        onOutput: (@MainActor (String) -> Void)? = nil,
        session: URLSession? = nil
    ) async throws -> AgentToolCompletion {
        let urlSession = session ?? URLSession(configuration: .default)
        let requestID = "iosba-\(UUID().uuidString.lowercased())"
        var modelName = generationModelID(model)
        if modelName.isEmpty {
            if let cached = ModelCatalogCache.load(provider: .codex, baseURL: "codex-cli://local"), let pick = automaticModel(from: cached.models.map(\.id)) {
                modelName = pick
            } else if let fetched = try? await fetchModels(session: urlSession), let pick = automaticModel(from: fetched) {
                modelName = pick
            } else {
                modelName = defaultModel
            }
        }
        let installation = installationID()
        let body = codexRequestBody(messages: messages, modelName: modelName, requestID: requestID, installation: installation, tools: tools)
        let payload = try JSONSerialization.data(withJSONObject: body)
        let toolNote = tools.isEmpty ? "" : " · \(tools.count) native tool\(tools.count == 1 ? "" : "s")"
        await onOutput?("Using Codex OAuth (ChatGPT subscription) · model \(modelName) — streaming Responses API\(toolNote)…")
        let result = try await AgentRequestRetry.run(label: "Codex OAuth", onOutput: onOutput) {
            try await performResponses(payload: payload, model: modelName, session: urlSession, onOutput: onOutput, allowRefresh: true)
        }
        return AgentToolCompletion(text: result.text, toolCalls: result.toolCalls)
    }

    private struct CodexStreamResult {
        let text: String
        let toolCalls: [AgentToolCall]
    }

    private static func performResponses(payload: Data, model: String, session: URLSession, onOutput: (@MainActor (String) -> Void)?, allowRefresh: Bool) async throws -> CodexStreamResult {
        let auth = try await validAccessToken(session: session)
        let requestID = "iosba-\(UUID().uuidString.lowercased())"
        var request = URLRequest(url: URL(string: "\(upstreamBase)/responses")!)
        request.httpMethod = "POST"
        request.httpBody = payload
        applyHeaders(&request, access: auth.access, accountID: auth.accountID, sessionID: requestID, threadID: requestID)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = AgentClient.defaultResourceTimeout
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AgentError.http("Invalid response from Codex OAuth.") }
        if http.statusCode == 401, allowRefresh {
            bytes.task.cancel()
            return try await performResponses(payload: payload, model: model, session: session, onOutput: onOutput, allowRefresh: false)
        }
        if !(200...299).contains(http.statusCode) {
            var errorLines: [String] = []
            for try await line in bytes.lines {
                errorLines.append(line)
                if errorLines.joined(separator: "\n").count > 2000 { break }
            }
            let text = errorLines.joined(separator: "\n")
            if http.statusCode == 401 {
                SettingsDatabase.set(true, forKey: "codex.oauth.reconnect_required.v1")
                throw AgentError.configuration(reconnectMessage)
            }
            throw AgentError.http("Codex OAuth request failed (\(http.statusCode)): \(text.isEmpty ? "no details" : String(text.prefix(600)))")
        }

        var streamed = ""
        var completedText = ""
        var dataLines: [String] = []
        var lastEventName = ""
        var streamError = ""
        var callOrder: [String] = []
        var callState: [String: (callID: String, name: String, arguments: String)] = [:]
        var completedCalls: [AgentToolCall] = []

        func updateCall(itemID: String?, callID: String?, name: String?, arguments: String?, delta: String?) {
            var key = itemID?.isEmpty == false ? itemID! : (callID?.isEmpty == false ? callID! : (name?.isEmpty == false ? name! : "call-\(UUID().uuidString.lowercased())"))
            if let existing = callOrder.first(where: { existingKey in
                guard let state = callState[existingKey] else { return false }
                if let callID, !callID.isEmpty, state.callID == callID { return true }
                if let name, !name.isEmpty, state.name == name, callID?.isEmpty != false { return true }
                return false
            }) {
                key = existing
            }
            if var current = callState[key] {
                if let callID, !callID.isEmpty { current.callID = callID }
                if let name, !name.isEmpty { current.name = name }
                if let arguments, !arguments.isEmpty { current.arguments = arguments }
                if let delta { current.arguments += delta }
                callState[key] = current
            } else {
                callOrder.append(key)
                callState[key] = (
                    callID: (callID?.isEmpty == false ? callID! : key),
                    name: name ?? "",
                    arguments: (arguments ?? "") + (delta ?? "")
                )
            }
        }

        func flushEvent() async {
            guard !dataLines.isEmpty else { return }
            let jsonText = dataLines.joined(separator: "\n")
            dataLines.removeAll()
            guard let parsed = parseCodexEvent(jsonText: jsonText, fallbackType: lastEventName) else { return }
            if let error = parsed.error, !error.isEmpty { streamError = error }
            if let delta = parsed.delta, !delta.isEmpty {
                var piece = delta
                if parsed.type == "response.output_text.delta" || parsed.type == "response.text.delta" {
                    if streamed.isEmpty { piece = String(piece.drop(while: { $0.isWhitespace })) }
                    streamed += piece
                } else if streamed.isEmpty {
                    streamed = piece
                }
            }
            if let completed = parsed.completedText, !completed.isEmpty { completedText = completed }
            if !parsed.functionCalls.isEmpty { completedCalls = parsed.functionCalls }
            if parsed.functionCall != nil || parsed.itemID != nil || parsed.callID != nil || parsed.functionName != nil || parsed.argumentsDelta != nil || parsed.argumentsDone != nil {
                updateCall(
                    itemID: parsed.itemID,
                    callID: parsed.callID,
                    name: parsed.functionName,
                    arguments: parsed.argumentsDone,
                    delta: parsed.argumentsDelta
                )
            }
        }

        do {
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if line.isEmpty {
                    await flushEvent()
                    if !streamError.isEmpty { break }
                    continue
                }
                if line.hasPrefix("event:") {
                    await flushEvent()
                    lastEventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
                } else if line.hasPrefix("data:") {
                    dataLines.append(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                }
            }
            await flushEvent()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        if !streamError.isEmpty {
            if streamError.lowercased().contains("flagged as potentially violating") || streamError.lowercased().contains("usage policy") {
                throw AgentError.configuration("Codex OAuth refused the prompt with OpenAI's usage-policy filter before the agent could respond. This is not a terminal or workspace error: try a shorter, differently worded prompt, or choose another AI provider in AI Settings. Details: \(streamError)")
            }
            if streamError.lowercased().contains("unauthorized") || streamError.lowercased().contains("token") {
                throw AgentError.configuration("Codex OAuth error: \(streamError)")
            }
            throw AgentError.http("Codex OAuth error: \(streamError)")
        }
        let final = streamed.isEmpty ? completedText : streamed
        let accumulatedCalls: [AgentToolCall] = callOrder.compactMap { key in
            guard let state = callState[key], !state.name.isEmpty else { return nil }
            let args = state.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
            return AgentToolCall(id: state.callID.isEmpty ? key : state.callID, name: state.name, arguments: args.isEmpty ? "{}" : args)
        }
        let calls = completedCalls.isEmpty ? accumulatedCalls : completedCalls
        guard !final.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !calls.isEmpty else {
            throw AgentError.invalidResponse("Codex OAuth returned no text response.")
        }
        if calls.isEmpty {
            await onOutput?("Codex OAuth response received — \(final.count) characters. Parsing and validating files…")
        } else {
            await onOutput?("Codex OAuth response received — \(calls.count) tool call\(calls.count == 1 ? "" : "s").")
        }
        return CodexStreamResult(text: final, toolCalls: calls)
    }

    // MARK: - HTTP helpers

    private static func applyHeaders(_ request: inout URLRequest, access: String, accountID: String, sessionID: String, threadID: String) {
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.setValue(accountID, forHTTPHeaderField: "chatgpt-account-id")
        request.setValue("responses=experimental", forHTTPHeaderField: "OpenAI-Beta")
        request.setValue(originator, forHTTPHeaderField: "originator")
        request.setValue(sessionID, forHTTPHeaderField: "session-id")
        request.setValue(threadID, forHTTPHeaderField: "thread-id")
        request.setValue(installationID(), forHTTPHeaderField: "x-codex-installation-id")
        request.setValue("ios-build-assistant", forHTTPHeaderField: "x-codex-window-id")
        request.setValue("iOSBuildAssistant/1.0", forHTTPHeaderField: "User-Agent")
        if let version = codexCLIVersionNumber() { request.setValue(version, forHTTPHeaderField: "version") }
    }

    private static func installationID() -> String {
        if let existing = SettingsDatabase.string(forKey: installationKey), !existing.isEmpty { return existing }
        let id = UUID().uuidString.lowercased()
        SettingsDatabase.set(id, forKey: installationKey)
        return id
    }

    private static func formBody(_ values: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return values.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&").data(using: .utf8) ?? Data()
    }

    private static func ensureOK(data: Data, response: URLResponse, prefix: String) throws {
        guard let http = response as? HTTPURLResponse else { throw AgentError.http("\(prefix): invalid response.") }
        guard (200...299).contains(http.statusCode) else {
            var message = "\(prefix) (\(http.statusCode))"
            if let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let desc = payload["error_description"] as? String, !desc.isEmpty { message += ": \(desc)" }
                else if let error = payload["error"] as? String, !error.isEmpty { message += ": \(error)" }
                else if let errorObj = payload["error"] as? [String: Any], let desc = errorObj["message"] as? String { message += ": \(desc)" }
            }
            throw AgentError.http(message)
        }
    }
}


struct CodexUsageWindow: Codable, Equatable {
    let title: String
    let label: String
    let usedPercent: Double
    let remainingPercent: Double
    let resetsAt: Date?
    let windowSeconds: Double?

    var resetLabel: String {
        guard let resetsAt else { return "" }
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let remaining = resetsAt.timeIntervalSinceNow
        if remaining <= 0 { return "resets soon" }
        if remaining < 3600 { return "resets in \(max(1, Int(remaining / 60)))m" }
        if remaining < 86_400 { return "resets in \(Int(remaining / 3600))h \(Int(remaining.truncatingRemainder(dividingBy: 3600) / 60))m" }
        return "resets \(formatter.string(from: resetsAt))"
    }
}

struct CodexUsage: Codable, Equatable {
    let primary: CodexUsageWindow?
    let secondary: CodexUsageWindow?
    let fetchedAt: Date
    static let storageKey = "codex.oauth.usage.v1"

    var sessionWindow: CodexUsageWindow? { primary }
    var weeklyWindow: CodexUsageWindow? { secondary }

    func saveCache() {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(self) { SettingsDatabase.set(data, forKey: Self.storageKey) }
    }

    static func cached() -> CodexUsage? {
        guard let data = SettingsDatabase.data(forKey: storageKey) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(CodexUsage.self, from: data)
    }
}

extension CodexOAuth {
    /// Fetches the ChatGPT Codex usage/rate-limit windows (5-hour session and
    /// weekly) from the same Codex backend Agent Zero reads. No files are written
    /// outside the settings database.
    static func fetchUsage(session: URLSession = .shared) async throws -> CodexUsage {
        let auth = try await validAccessToken(session: session)
        let candidates = [
            "\(upstreamBase)/usage",
            "https://chatgpt.com/backend-api/wham/usage",
            "https://chatgpt.com/api/codex/usage",
        ]
        var lastError: Error = AgentError.http("Could not load Codex usage.")
        for urlString in candidates {
            guard let url = URL(string: urlString) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue("Bearer \(auth.access)", forHTTPHeaderField: "Authorization")
            request.setValue(auth.accountID, forHTTPHeaderField: "chatgpt-account-id")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("codex-cli", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 30
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    if let http = response as? HTTPURLResponse, http.statusCode == 401 {
                        lastError = AgentError.configuration(reconnectMessage)
                    } else {
                        lastError = AgentError.http("Codex usage request failed.")
                    }
                    continue
                }
                var headers: [String: String] = [:]
                for (key, value) in http.allHeaderFields {
                    headers[String(describing: key).lowercased()] = String(describing: value)
                }
                let usage = try parseUsage(data: data, headers: headers, now: Date())
                usage.saveCache()
                return usage
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Pure parser for the Codex usage payload/headers (testable without network).
    static func parseUsage(data: Data, headers: [String: String] = [:], now: Date = Date()) throws -> CodexUsage {
        let payload = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let root = payload
        let rateLimit = (root["rate_limit"] as? [String: Any]) ?? (root["rateLimits"] as? [String: Any]) ?? root
        func number(_ value: Any?) -> Double? {
            if let d = value as? Double { return d }
            if let i = value as? Int { return Double(i) }
            if let s = value as? String { return Double(s) }
            return nil
        }
        func first(_ values: Any?...) -> Any? { for value in values { if let value, !(value is NSNull) { return value } }; return nil }
        func parseEpoch(_ value: Any?) -> Date? {
            if let n = number(value) { return Date(timeIntervalSince1970: n > 1_000_000_000_000 ? n / 1000 : n) }
            if let s = value as? String {
                if let n = Double(s) { return Date(timeIntervalSince1970: n > 1_000_000_000_000 ? n / 1000 : n) }
                let iso = ISO8601DateFormatter()
                return iso.date(from: s)
            }
            return nil
        }
        func window(_ raw: Any?, title: String, fallback: [String: Any]) -> CodexUsageWindow? {
            let dict = (raw as? [String: Any]) ?? fallback
            guard let used = number(first(dict["used_percent"], dict["usedPercent"], dict["utilization"], dict["usage_percent"])) else { return nil }
            let clamped = max(0, min(100, used))
            let seconds = number(first(dict["limit_window_seconds"], dict["window_seconds"], dict["windowSeconds"], dict["windowDurationSeconds"]))
                ?? number(first(dict["window_minutes"], dict["windowMinutes"], dict["windowDurationMins"])).map { $0 * 60 }
            let reset = parseEpoch(first(dict["reset_at"], dict["resets_at"], dict["resetsAt"], dict["resetAt"]))
            let label: String
            if let seconds {
                if seconds >= 17_940 && seconds <= 18_060 { label = "5h" }
                else if seconds >= 604_000 && seconds <= 605_000 { label = "7d" }
                else if seconds >= 86_400 && seconds.truncatingRemainder(dividingBy: 86_400) == 0 { label = "\(Int(seconds / 86_400))d" }
                else if seconds >= 3_600 && seconds.truncatingRemainder(dividingBy: 3_600) == 0 { label = "\(Int(seconds / 3_600))h" }
                else if seconds >= 60 { label = "\(Int(seconds / 60))m" }
                else { label = "" }
            } else { label = "" }
            return CodexUsageWindow(title: title, label: label, usedPercent: clamped, remainingPercent: max(0, 100 - clamped), resetsAt: reset, windowSeconds: seconds)
        }
        let headerFallback: (String) -> [String: Any] = { prefix in
            var d: [String: Any] = [:]
            if let v = headers["x-codex-\(prefix)-used-percent"] { d["used_percent"] = v }
            if let v = headers["x-codex-\(prefix)-window-minutes"] { d["window_minutes"] = v }
            if let v = headers["x-codex-\(prefix)-resets-at"] { d["reset_at"] = v }
            return d
        }
        let primary = window(first(rateLimit["primary_window"], rateLimit["primary"], root["primary_window"]), title: "Session (5h)", fallback: headerFallback("primary"))
        let secondary = window(first(rateLimit["secondary_window"], rateLimit["secondary"], root["secondary_window"]), title: "Weekly", fallback: headerFallback("secondary"))
        guard primary != nil || secondary != nil else {
            throw AgentError.invalidResponse("Codex usage response did not include rate-limit windows.")
        }
        return CodexUsage(primary: primary, secondary: secondary, fetchedAt: now)
    }
}

extension Notification.Name {
    static let aiSettingsChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.aiSettingsChanged")
}
