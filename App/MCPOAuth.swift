import Foundation
import CryptoKit
import Network
import AppKit

/// OAuth 2.1 + PKCE sign-in for remote HTTP MCP servers, inspired by opencode's
/// `mcp/oauth.ts`: discovers the protected-resource and authorization-server
/// metadata, registers a client dynamically when the server supports it, opens
/// the authorization page in the default browser with a loopback redirect, and
/// stores the tokens under the same keychain/file store as MCP tokens. Expired
/// tokens are refreshed when an MCP tool connection or Test runs.
struct MCPOAuthTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
    var tokenType: String?
    var clientID: String?
    var clientSecret: String?
    var tokenEndpoint: String?
    var resource: String?

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return Date().addingTimeInterval(60) >= expiresAt
    }
}

struct MCPOAuthServerMetadata: Equatable {
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let registrationEndpoint: String?
    let resource: String?
    let scopes: [String]
}

enum MCPOAuthError: LocalizedError {
    case server(String)
    case notSupported(String)
    case cancelled
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .server(let message), .notSupported(let message), .invalidResponse(let message): return message
        case .cancelled: return "Sign in was cancelled."
        }
    }
}

enum MCPOAuthStore {
    static let accountPrefix = "mcp.oauth."

    static func account(for serverID: String) -> String { accountPrefix + serverID }

    static func load(serverID: String) -> MCPOAuthTokens? {
        guard let raw = AITokenStore.read(account: account(for: serverID)), let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MCPOAuthTokens.self, from: data)
    }

    @discardableResult
    static func save(_ tokens: MCPOAuthTokens, serverID: String) -> Bool {
        guard let data = try? JSONEncoder().encode(tokens), let raw = String(data: data, encoding: .utf8) else { return false }
        return AITokenStore.save(raw, account: account(for: serverID))
    }

    static func delete(serverID: String) {
        AITokenStore.delete(account: account(for: serverID))
    }

    static func hasTokens(serverID: String) -> Bool {
        load(serverID: serverID) != nil
    }

    static func validAccessToken(serverID: String) -> String? {
        guard let tokens = load(serverID: serverID), !tokens.isExpired, !tokens.accessToken.isEmpty else { return nil }
        return tokens.accessToken
    }
}

enum MCPOAuth {
    static let callbackSchemeHost = "127.0.0.1"

    // MARK: - PKCE

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func pkcePair() -> (verifier: String, challenge: String) {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = base64URL(Data(bytes))
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        return (verifier, challenge)
    }

    static func stateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    // MARK: - Metadata discovery

    static func parseProtectedResourceMetadata(_ data: Data) -> (resource: String?, authorizationServers: [String]) {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let servers = json?["authorization_servers"] as? [String] ?? []
        return (json?["resource"] as? String, servers)
    }

    static func parseAuthorizationServerMetadata(_ data: Data) -> MCPOAuthServerMetadata? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let authorization = json["authorization_endpoint"] as? String,
              let token = json["token_endpoint"] as? String else { return nil }
        return MCPOAuthServerMetadata(
            authorizationEndpoint: authorization,
            tokenEndpoint: token,
            registrationEndpoint: json["registration_endpoint"] as? String,
            resource: json["resource"] as? String,
            scopes: json["scopes_supported"] as? [String] ?? []
        )
    }

    static func protectedResourceMetadataURLs(serverURL: URL) -> [URL] {
        var candidates: [URL] = []
        if let host = serverURL.host, let scheme = serverURL.scheme {
            let base = "\(scheme)://\(host)" + (serverURL.port.map { ":\($0)" } ?? "")
            let path = serverURL.path == "/" ? "" : serverURL.path
            if !path.isEmpty, let url = URL(string: base + "/.well-known/oauth-protected-resource" + path) { candidates.append(url) }
            if let url = URL(string: base + "/.well-known/oauth-protected-resource") { candidates.append(url) }
        }
        return candidates
    }

    static func authorizationServerMetadataURLs(issuer: URL) -> [URL] {
        var candidates: [URL] = []
        let origin = "\(issuer.scheme ?? "https")://\(issuer.host ?? "")\(issuer.port.map { ":\($0)" } ?? "")"
        let path = issuer.path == "/" ? "" : issuer.path
        if let url = URL(string: origin + "/.well-known/oauth-authorization-server" + path) { candidates.append(url) }
        if let url = URL(string: origin + "/.well-known/openid-configuration" + path) { candidates.append(url) }
        if let url = URL(string: origin + "/.well-known/oauth-authorization-server") { candidates.append(url) }
        // Some servers publish the authorization server metadata at the issuer path itself.
        if let url = URL(string: origin + path + "/.well-known/openid-configuration") { candidates.append(url) }
        return candidates
    }

    /// Discovers the authorization server metadata for a remote MCP endpoint.
    static func discover(serverURL: URL, session: URLSession = .shared) async throws -> (metadata: MCPOAuthServerMetadata, resource: String?) {
        var authorizationIssuer: URL?
        var resource: String?
        for url in protectedResourceMetadataURLs(serverURL: serverURL) {
            guard let (data, response) = try? await session.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { continue }
            let parsed = parseProtectedResourceMetadata(data)
            resource = parsed.resource
            if let first = parsed.authorizationServers.first, let issuer = URL(string: first) {
                authorizationIssuer = issuer
                break
            }
        }
        let issuer = authorizationIssuer ?? serverURL
        for url in authorizationServerMetadataURLs(issuer: issuer) {
            if let (data, response) = try? await session.data(from: url),
               let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
               let metadata = parseAuthorizationServerMetadata(data) {
                return (metadata, resource)
            }
        }
        throw MCPOAuthError.notSupported("This MCP server did not publish OAuth metadata at its .well-known endpoints. It may use a static Bearer token instead.")
    }

    // MARK: - Dynamic client registration

    struct RegisteredClient {
        let clientID: String
        let clientSecret: String?
    }

    static func registerClient(metadata: MCPOAuthServerMetadata, redirectURI: String, session: URLSession = .shared) async throws -> RegisteredClient {
        guard let endpoint = metadata.registrationEndpoint, let url = URL(string: endpoint) else {
            throw MCPOAuthError.notSupported("The authorization server does not support dynamic client registration.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let body: [String: Any] = [
            "client_name": "iOS Build Assistant",
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let text = String(decoding: data.prefix(300), as: UTF8.self)
            throw MCPOAuthError.invalidResponse("Client registration failed: \(text)")
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let clientID = json?["client_id"] as? String, !clientID.isEmpty else {
            throw MCPOAuthError.invalidResponse("Client registration did not return a client_id.")
        }
        return RegisteredClient(clientID: clientID, clientSecret: json?["client_secret"] as? String)
    }

    // MARK: - Authorization URL & token exchange

    static func authorizationURL(metadata: MCPOAuthServerMetadata, clientID: String, redirectURI: String, state: String, challenge: String, scopes: [String]?) -> URL? {
        guard var components = URLComponents(string: metadata.authorizationEndpoint) else { return nil }
        var items = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        let requestedScopes = scopes ?? metadata.scopes
        if !requestedScopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: requestedScopes.joined(separator: " ")))
        }
        if let resource = metadata.resource {
            items.append(URLQueryItem(name: "resource", value: resource))
        }
        components.queryItems = items
        return components.url
    }

    static func tokenRequest(url: URL, fields: [String: String], session: URLSession = .shared) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        request.httpBody = (components.percentEncodedQuery ?? "").data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let text = String(decoding: data.prefix(400), as: UTF8.self)
            throw MCPOAuthError.invalidResponse("Token request failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)): \(text)")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw MCPOAuthError.invalidResponse("Token endpoint returned a non-JSON response.")
        }
        return json
    }

    static func tokens(from json: [String: Any], previous: MCPOAuthTokens? = nil, clientID: String? = nil, clientSecret: String? = nil, tokenEndpoint: String? = nil, resource: String? = nil) throws -> MCPOAuthTokens {
        guard let access = json["access_token"] as? String, !access.isEmpty else {
            throw MCPOAuthError.invalidResponse("Token response did not include an access_token.")
        }
        var expiresAt: Date?
        if let seconds = json["expires_in"] as? Double { expiresAt = Date().addingTimeInterval(seconds) }
        else if let seconds = json["expires_in"] as? Int { expiresAt = Date().addingTimeInterval(Double(seconds)) }
        return MCPOAuthTokens(
            accessToken: access,
            refreshToken: (json["refresh_token"] as? String) ?? previous?.refreshToken,
            expiresAt: expiresAt,
            tokenType: json["token_type"] as? String,
            clientID: clientID ?? previous?.clientID,
            clientSecret: clientSecret ?? previous?.clientSecret,
            tokenEndpoint: tokenEndpoint ?? previous?.tokenEndpoint,
            resource: resource ?? previous?.resource
        )
    }

    // MARK: - Sign in / refresh

    /// Runs the full sign-in flow: discovery → optional dynamic registration →
    /// PKCE authorization in the browser via a loopback redirect → token
    /// exchange. Returns the saved tokens.
    @MainActor
    static func signIn(server: MCPServerConfig, session: URLSession = .shared) async throws -> MCPOAuthTokens {
        guard let serverURL = URL(string: server.url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw MCPOAuthError.server("Enter a valid MCP server URL first.")
        }
        let (metadata, resource) = try await discover(serverURL: serverURL, session: session)
        let loopback = try LoopbackOAuthServer()
        let redirectURI = loopback.redirectURI
        var client: RegisteredClient
        if let existing = MCPOAuthStore.load(serverID: server.id), let clientID = existing.clientID {
            client = RegisteredClient(clientID: clientID, clientSecret: existing.clientSecret)
        } else {
            client = try await registerClient(metadata: metadata, redirectURI: redirectURI, session: session)
        }
        let pkce = pkcePair()
        let state = stateToken()
        guard let authURL = authorizationURL(metadata: metadata, clientID: client.clientID, redirectURI: redirectURI, state: state, challenge: pkce.challenge, scopes: nil) else {
            throw MCPOAuthError.invalidResponse("The authorization endpoint URL is invalid.")
        }
        defer { loopback.stop() }
        loopback.start()
        NSApp.activate(ignoringOtherApps: true)
        NSWorkspace.shared.open(authURL)
        let callback = try await loopback.waitForCallback(timeout: 300)
        if let error = callback.error {
            throw MCPOAuthError.server("Authorization was refused: \(error)")
        }
        guard callback.state == state else {
            throw MCPOAuthError.invalidResponse("OAuth state mismatch — sign in again.")
        }
        guard let code = callback.code else {
            throw MCPOAuthError.cancelled
        }
        guard let tokenURL = URL(string: metadata.tokenEndpoint) else {
            throw MCPOAuthError.invalidResponse("The token endpoint URL is invalid.")
        }
        var fields = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": client.clientID,
            "code_verifier": pkce.verifier,
        ]
        if let secret = client.clientSecret { fields["client_secret"] = secret }
        if let resource { fields["resource"] = resource }
        let json = try await tokenRequest(url: tokenURL, fields: fields, session: session)
        let tokens = try tokens(from: json, clientID: client.clientID, clientSecret: client.clientSecret, tokenEndpoint: metadata.tokenEndpoint, resource: resource)
        MCPOAuthStore.save(tokens, serverID: server.id)
        return tokens
    }

    /// Returns a valid access token, refreshing an expired one with its refresh
    /// token when possible. Returns nil when there is no OAuth session.
    static func accessToken(for server: MCPServerConfig, session: URLSession = .shared) async -> String? {
        guard let tokens = MCPOAuthStore.load(serverID: server.id) else { return nil }
        if !tokens.isExpired { return tokens.accessToken }
        return await refresh(tokens: tokens, serverID: server.id, session: session)
    }

    static func refresh(tokens: MCPOAuthTokens, serverID: String, session: URLSession = .shared) async -> String? {
        guard let refreshToken = tokens.refreshToken, !refreshToken.isEmpty,
              let clientID = tokens.clientID, let endpoint = tokens.tokenEndpoint, let url = URL(string: endpoint) else {
            return nil
        }
        var fields = ["grant_type": "refresh_token", "refresh_token": refreshToken, "client_id": clientID]
        if let secret = tokens.clientSecret { fields["client_secret"] = secret }
        guard let json = try? await tokenRequest(url: url, fields: fields, session: session),
              let updated = try? self.tokens(from: json, previous: tokens) else { return nil }
        MCPOAuthStore.save(updated, serverID: serverID)
        return updated.accessToken
    }

    static func signOut(serverID: String) {
        MCPOAuthStore.delete(serverID: serverID)
    }
}

/// Tiny loopback HTTP listener used as the OAuth redirect URI: it accepts one
/// GET /callback?code=…&state=… request, answers with a small HTML page and
/// resolves the waiting continuation.
final class LoopbackOAuthServer: @unchecked Sendable {
    struct Callback {
        let code: String?
        let state: String?
        let error: String?
    }

    private var listener: NWListener?
    private var port: UInt16 = 0
    private let queue = DispatchQueue(label: "iosba.mcp.oauth.loopback")
    private var continuation: CheckedContinuation<Callback, Error>?
    private var pending: Callback?
    private let lock = NSLock()
    private var stopped = false

    init() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters, on: .any)
    }

    var redirectURI: String {
        "http://\(MCPOAuth.callbackSchemeHost):\(port)/callback"
    }

    func start() {
        guard let listener else { return }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        // Wait for the port to become available.
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                self?.port = listener.port?.rawValue ?? 0
                ready.signal()
            } else if case .failed = state {
                ready.signal()
            }
        }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
        listener?.cancel()
        listener = nil
    }

    func waitForCallback(timeout: TimeInterval) async throws -> Callback {
        lock.lock()
        if let pending {
            lock.unlock()
            return pending
        }
        lock.unlock()
        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if let pending {
                lock.unlock()
                continuation.resume(returning: pending)
                return
            }
            self.continuation = continuation
            lock.unlock()
            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                self?.finish(.failure(MCPOAuthError.invalidResponse("Sign in timed out — close the browser tab and try again.")))
            }
        }
    }

    private func finish(_ result: Result<Callback, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        switch result {
        case .success(let callback): continuation?.resume(returning: callback)
        case .failure(let error): continuation?.resume(throwing: error)
        }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return }
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let firstLine = request.components(separatedBy: "\r\n").first ?? ""
            let callback = Self.parseCallback(requestLine: firstLine)
            let body = """
            <html><head><title>iOS Build Assistant</title></head><body style="font-family:-apple-system;padding:32px"><h2>iOS Build Assistant</h2><p>\(callback.error == nil ? "Signed in to the MCP server. You can close this tab and return to the app." : "Sign in failed: \(callback.error ?? "").")</p></body></html>
            """
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
            self.lock.lock()
            self.pending = callback
            let continuation = self.continuation
            self.continuation = nil
            self.lock.unlock()
            continuation?.resume(returning: callback)
            self.stop()
        }
    }

    /// Parses `GET /callback?code=…&state=…&error=… HTTP/1.1`.
    static func parseCallback(requestLine: String) -> Callback {
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, let components = URLComponents(string: "http://localhost" + String(parts[1])) else {
            return Callback(code: nil, state: nil, error: "malformed callback")
        }
        let items = components.queryItems ?? []
        let code = items.first { $0.name == "code" }?.value
        let state = items.first { $0.name == "state" }?.value
        let error = items.first { $0.name == "error" }?.value ?? items.first { $0.name == "error_description" }?.value
        return Callback(code: code, state: state, error: error)
    }
}
