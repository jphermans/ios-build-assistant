import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Minimal project types so CodingAgent can be compiled into this headless test.
enum ProjectDeviceSupport: String { case phone = "iPhone", pad = "iPad", universal = "iPhone + iPad" }

struct NewProjectRequest {
    let name: String
    let organization: String
    let minimum: String
    let devices: ProjectDeviceSupport
    let destination: URL

    init(name: String, organization: String = "com.example", minimum: String = "18.0", devices: ProjectDeviceSupport = .phone, destination: URL = URL(fileURLWithPath: "/tmp")) {
        self.name = name
        self.organization = organization
        self.minimum = minimum
        self.devices = devices
        self.destination = destination
    }

    var bundleID: String { "\(organization).\(name)" }
}

final class TestLog {
    private(set) var lines: [String] = []
    func append(_ line: String) { lines.append(line) }
    func contains(_ needle: String) -> Bool { lines.contains { $0.contains(needle) } }
}

final class MockRecorder {
    var chatRequests: [String] = []
    var chatBodies: [String] = []
    var scenario = "modelLevel"
}

final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: NSError(domain: "Mock", code: 1))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@main
struct QuotaTests {
    static var failures = 0

    static func check(_ condition: Bool, _ message: String) {
        if condition {
            print("✓ \(message)")
        } else {
            failures += 1
            print("✗ \(message)")
        }
    }

    static func approx(_ date: Date?, _ expected: Date, tolerance: TimeInterval = 2) -> Bool {
        guard let date else { return false }
        return abs(date.timeIntervalSince(expected)) <= tolerance
    }

    static func pixelRGB(_ png: Data, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8)? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let cropped = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)),
              let provider = cropped.dataProvider?.data,
              let bytes = CFDataGetBytePtr(provider) else { return nil }
        return (bytes[0], bytes[1], bytes[2])
    }

    static func makeTestPNG(width: Int = 64, height: Int = 64, transparent: Bool = true) -> Data? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let alpha = transparent ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: alpha) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if transparent { context.clear(rect) } else {
            context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
            context.fill(rect)
        }
        context.setFillColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        // Magenta marker in the bottom-right corner simulates the free service wordmark.
        context.setFillColor(red: 1, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: width * 3 / 4, y: 0, width: width / 4, height: max(2, height / 10)))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    static func main() async throws {
        let defaults = UserDefaults.standard
        PaidTierStore.clear()
        for key in ["ai.freeModelRouter.v1", "ai.autoSwitchFreeModels.v1", "ai.crossProviderFreeModels.v1", "ai.freeQuota.v1"] {
            defaults.removeObject(forKey: key)
        }

        // Router persistence: current JSON Data format and legacy dictionary migration.
        FreeModelRouterStore.saveRoutes(["z-ai/glm-5.3:free", "google/gemma-4-31b-it:free", "z-ai/glm-5.3:free"], for: .openRouter)
        check(FreeModelRouterStore.routes(for: .openRouter) == ["z-ai/glm-5.3:free", "google/gemma-4-31b-it:free"], "routes round-trip, deduplicated and persisted as JSON Data")
        check(defaults.data(forKey: "ai.freeModelRouter.v1") != nil, "router storage is Data, matching the loader")

        defaults.set(["OpenRouter": ["legacy/model:free"]], forKey: "ai.freeModelRouter.v1")
        check(FreeModelRouterStore.routes(for: .openRouter) == ["legacy/model:free"], "legacy dictionary router saves are migrated")
        check(defaults.data(forKey: "ai.freeModelRouter.v1") != nil, "migrated router storage is JSON Data")

        FreeModelRouterStore.saveRoutes(["z-ai/glm-5.3:free"], for: .openRouter)
        let plan = AgentRoutingPlan.current(for: .openRouter)
        check(plan.routerModels == ["z-ai/glm-5.3:free"], "AgentRoutingPlan reads saved routes")
        check(plan.crossProviderEnabled, "cross-provider fallback defaults on")
        FreeModelRouterStore.setCrossProviderEnabled(false)
        check(!FreeModelRouterStore.crossProviderEnabled, "cross-provider fallback can be disabled")
        FreeModelRouterStore.setCrossProviderEnabled(true)
        FreeModelRouterStore.setEnabled(false)
        check(!AgentRoutingPlan.current(for: .openRouter).isActive, "router plan is inactive when auto-switch is off")
        FreeModelRouterStore.setEnabled(true)

        // Model ranking used for cross-provider candidates.
        let googleModels = [
            ProviderModel(id: "gemini-2.5-pro", name: nil, isFree: nil),
            ProviderModel(id: "gemini-2.5-flash", name: nil, isFree: nil),
            ProviderModel(id: "gemini-2.5-flash-lite", name: nil, isFree: nil),
        ]
        let ranked = ModelCatalog.rankedModelIDs(for: .google, from: googleModels, limit: 2)
        check(ranked == ["gemini-2.5-flash", "gemini-2.5-flash-lite"], "cross-provider ranking prefers free-tier flash models")
        check(AIProviderKind.google.supportsFreeTierFallback && AIProviderKind.groq.supportsFreeTierFallback && !AIProviderKind.openAI.supportsFreeTierFallback, "free-tier fallback provider policy")

        // OpenRouter platform 429: whole free pool is marked, paid models and other providers are unaffected.
        FreeQuotaStore.resetAll()
        let now = Date(timeIntervalSince1970: 1_800_000_000) // fixed instant
        let reset = now.addingTimeInterval(6 * 3600)
        let platform429 = ProviderHTTPError(
            status: 429,
            message: "Provider error (429): Rate limit exceeded",
            retryAfter: nil,
            rateLimitReset: reset,
            hasRateLimitHeaders: true,
            errorType: "rate_limit_exceeded",
            providerCode: nil,
            bodyText: #"{"error":{"code":429,"message":"Rate limit exceeded","metadata":{"error_type":"rate_limit_exceeded"}}}"#
        )
        let platformEntry = FreeQuotaStore.recordFailure(AgentError.providerHTTP(platform429), provider: .openRouter, model: "z-ai/glm-5.3:free", isFreeModel: true, now: now)
        check(platformEntry?.scope == .provider, "OpenRouter platform 429 marks the provider free pool")
        check(platformEntry?.kind == .tokensExhausted, "multi-hour OpenRouter free cap is tokensExhausted")
        check(platformEntry?.symbolName == "exclamationmark.triangle.fill", "no-free-tokens entry has warning icon")
        check(approx(platformEntry?.until, reset), "OpenRouter reset timestamp is honoured")
        check(FreeQuotaStore.isBlocked(provider: .openRouter, model: "google/gemma-4-31b-it:free", isFree: true, now: now), "provider pool blocks another OpenRouter free model")
        check(!FreeQuotaStore.isBlocked(provider: .openRouter, model: "openai/gpt-4o-mini", isFree: false, now: now), "provider pool does not mark an OpenRouter paid model")
        check(!FreeQuotaStore.isBlocked(provider: .google, model: "gemini-2.5-flash", isFree: true, now: now), "OpenRouter pool does not affect another provider")
        check(FreeQuotaStore.exhaustion(provider: .openRouter, model: "google/gemma-4-31b-it:free", isFree: true, now: now.addingTimeInterval(7 * 3600)) == nil, "quota mark expires after reset time")
        check(platform429.isRoutable, "OpenRouter platform 429 is routable")

        // OpenRouter upstream 429: only that model is cooled down.
        FreeQuotaStore.resetAll()
        let upstream429 = ProviderHTTPError(
            status: 429,
            message: "Provider error (429): Rate limit exceeded",
            retryAfter: now.addingTimeInterval(90),
            rateLimitReset: nil,
            hasRateLimitHeaders: false,
            errorType: "rate_limit_exceeded",
            providerCode: "openai",
            bodyText: "upstream provider is rate limiting requests"
        )
        let upstreamEntry = FreeQuotaStore.recordFailure(AgentError.providerHTTP(upstream429), provider: .openRouter, model: "google/gemma-4-31b-it:free", isFreeModel: true, now: now)
        check(upstreamEntry?.scope == .model, "OpenRouter upstream 429 marks only the model")
        check(upstreamEntry?.kind == .rateLimited, "short upstream cooldown is rateLimited")
        check(approx(upstreamEntry?.until, now.addingTimeInterval(90)), "Retry-After is honoured")
        check(FreeQuotaStore.isBlocked(provider: .openRouter, model: "google/gemma-4-31b-it:free", isFree: true, now: now), "upstream-failed model is blocked")
        check(!FreeQuotaStore.isBlocked(provider: .openRouter, model: "z-ai/glm-5.3:free", isFree: true, now: now), "another free model remains available after an upstream 429")

        // Paid OpenRouter 429 is not tracked as free quota; 402 is provider-wide.
        FreeQuotaStore.resetAll()
        let paid429 = ProviderHTTPError(status: 429, message: "Provider error (429): Rate limit exceeded", retryAfter: now.addingTimeInterval(30), rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "rate limit")
        check(FreeQuotaStore.recordFailure(AgentError.providerHTTP(paid429), provider: .openRouter, model: "openai/gpt-4o-mini", isFreeModel: false, now: now) == nil, "paid model 429 is not marked as free quota")
        let p402 = ProviderHTTPError(status: 402, message: "Provider error (402): Insufficient credits", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "insufficient credits")
        let e402 = FreeQuotaStore.recordFailure(AgentError.providerHTTP(p402), provider: .google, model: "gemini-2.5-flash", isFreeModel: true, now: now)
        check(e402?.scope == .provider && e402?.kind == .tokensExhausted, "402 out-of-credits marks the provider free tier")
        check(approx(e402?.until, now.addingTimeInterval(86_400)), "402 lasts 24 hours")
        check(p402.isRoutable, "402 is routable to another free model/provider")

        // Google daily 429 without Retry-After resets at next midnight Pacific.
        FreeQuotaStore.resetAll()
        let googleNow = Date(timeIntervalSince1970: 1_800_000_000)
        let googleDaily = ProviderHTTPError(status: 429, message: "Provider error (429): Quota exceeded", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: "RESOURCE_EXHAUSTED", providerCode: nil, bodyText: "quota exceeded for per day requests")
        let googleEntry = FreeQuotaStore.recordFailure(AgentError.providerHTTP(googleDaily), provider: .google, model: "gemini-2.5-flash", isFreeModel: true, now: googleNow)
        if let until = googleEntry?.until {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
            let comps = cal.dateComponents([.hour, .minute], from: until)
            check(comps.hour == 0 && comps.minute == 0, "Google daily quota resets at midnight Pacific")
            check(until > googleNow && until.timeIntervalSince(googleNow) <= 86_400, "Google reset is the next midnight within a day")
        } else {
            check(false, "Google daily 429 creates a quota entry")
        }
        check(googleEntry?.scope == .model && googleEntry?.kind == .tokensExhausted, "Google daily 429 marks that model as tokensExhausted")

        // Auth failures are not quota switches; model/tier failures are model unavailable.
        FreeQuotaStore.resetAll()
        let auth401 = ProviderHTTPError(status: 401, message: "Provider error (401): Invalid API key", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: "invalid_api_key", providerCode: nil, bodyText: "invalid api key")
        check(!auth401.isRoutable, "401 invalid API key stops for a settings change")
        check(FreeQuotaStore.recordFailure(AgentError.providerHTTP(p402.with(status: 401)), provider: .google, model: "gemini-2.5-flash", isFreeModel: true, now: now) == nil, "401 is not recorded as quota exhaustion")
        let tier403 = ProviderHTTPError(status: 403, message: "Provider error (403): Model not available on this tier", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "model not available on this tier")
        let e403 = FreeQuotaStore.recordFailure(AgentError.providerHTTP(tier403), provider: .google, model: "gemini-2.5-pro", isFreeModel: true, now: now)
        check(e403?.scope == .model && e403?.kind == .modelUnavailable, "403 model/tier error marks that model unavailable")
        check(tier403.isRoutable, "403 model tier failure is routable")
        let auth403 = ProviderHTTPError(status: 403, message: "Provider error (403): Forbidden: invalid API key", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "forbidden invalid api key")
        check(!auth403.isRoutable, "403 authentication error stops for a settings fix")

        // Network timeouts and HTTP 408/504 become short model-level cooldowns (clock indicator), not 24h exhaustion.
        let timeoutNow = Date(timeIntervalSince1970: 1_800_000_000)
        FreeQuotaStore.resetAll()
        let urlerrTimeout = FreeQuotaStore.recordFailure(URLError(.timedOut), provider: .nvidia, model: "nvidia/nemotron-3.5-decision-8b", isFreeModel: true, now: timeoutNow)
        check(urlerrTimeout?.scope == .model && urlerrTimeout?.kind == .timeout && urlerrTimeout?.symbolName == "clock.fill", "URLError.timedOut records a temporary model cooldown with the clock icon")
        check(urlerrTimeout.map { abs($0.until.timeIntervalSince(timeoutNow) - FreeQuotaStore.timeoutCooldownSeconds) < 1 } ?? false, "timeout cooldown is 5 minutes (300s), not 24 hours")
        check(urlerrTimeout?.provider == "NVIDIA NIM" && urlerrTimeout?.model == "nvidia/nemotron-3.5-decision-8b", "timeout cooldown is model-level on the timed-out provider")
        check(FreeQuotaStore.providerExhaustion(provider: .nvidia, now: timeoutNow.addingTimeInterval(1)) == nil, "timeout does not mark the whole provider as out of free tokens")
        check(FreeQuotaStore.exhaustion(provider: .nvidia, model: "nvidia/nemotron-3.5-decision-8b", isFree: true, now: timeoutNow.addingTimeInterval(301)) == nil, "timeout cooldown expires after 5 minutes")
        let nsTimeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, userInfo: [NSLocalizedDescriptionKey: "The request timed out."])
        let nseTimeoutEntry = FreeQuotaStore.recordFailure(nsTimeout, provider: .groq, model: "llama-3.3-70b-versatile", isFreeModel: true, now: timeoutNow)
        check(nseTimeoutEntry?.kind == .timeout && nseTimeoutEntry?.scope == .model, "NSURLErrorTimedOut NSError records a short model cooldown")
        let structuredTimeout = AgentError.timeout(RequestTimeoutInfo(provider: "NVIDIA NIM", model: "moonshotai/kimi-k3.1-pro", seconds: 180))
        let structuredEntry = FreeQuotaStore.recordFailure(structuredTimeout, provider: .nvidia, model: "moonshotai/kimi-k3.1-pro", isFreeModel: true, now: timeoutNow)
        check(structuredEntry?.kind == .timeout && structuredEntry?.reason.contains("180s") == true, "AgentError.timeout records a 5m cooldown with the timeout duration in its reason")
        let gateway504 = ProviderHTTPError(status: 504, message: "Provider error (504): gateway timeout", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "gateway timeout")
        let entry504 = FreeQuotaStore.recordFailure(AgentError.providerHTTP(gateway504), provider: .nvidia, model: "qwen/qwen4-35b-a3b", isFreeModel: true, now: timeoutNow)
        check(entry504?.scope == .model && entry504?.kind == .timeout && abs((entry504?.until.timeIntervalSince(timeoutNow) ?? 0) - 300) < 1, "HTTP 504 gateway timeout records a 5m model cooldown")
        let gateway408 = gateway504.with(status: 408)
        let entry408 = FreeQuotaStore.recordFailure(AgentError.providerHTTP(gateway408), provider: .nvidia, model: "z-ai/glm-5.3-flash", isFreeModel: true, now: timeoutNow)
        check(entry408?.scope == .model && entry408?.kind == .timeout && abs((entry408?.until.timeIntervalSince(timeoutNow) ?? 0) - 300) < 1, "HTTP 408 request timeout records a 5m model cooldown")

        // Persistence and success clearing.
        FreeQuotaStore.resetAll()
        _ = FreeQuotaStore.recordFailure(AgentError.providerHTTP(platform429), provider: .openRouter, model: "z-ai/glm-5.3:free", isFreeModel: true, now: Date())
        check(FreeQuotaStore.hasActiveEntries(), "quota entries are persisted in UserDefaults")
        FreeQuotaStore.recordSuccess(provider: .openRouter, model: "z-ai/glm-5.3:free")
        check(!FreeQuotaStore.hasActiveEntries(), "a successful request clears the provider/model quota mark")

        // AgentClient HTTP parsing: headers and metadata become ProviderHTTPError.
        let fixedNow = Date()
        let resetMS = Int((fixedNow.addingTimeInterval(7200).timeIntervalSince1970 * 1000).rounded())
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 429,
                httpVersion: nil,
                headerFields: [
                    "Content-Type": "application/json",
                    "X-RateLimit-Limit": "50",
                    "X-RateLimit-Remaining": "0",
                    "X-RateLimit-Reset": "\(resetMS)",
                ]
            )!
            let body = #"{"error":{"code":429,"message":"Rate limit exceeded","metadata":{"error_type":"rate_limit_exceeded"}}}"#
            return (response, body.data(using: .utf8)!)
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let client = AgentClient(session: URLSession(configuration: config))
        let settings = AISettings(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", model: "z-ai/glm-5.3:free")
        do {
            _ = try await client.complete(messages: [AgentMessage(role: .user, content: "hi")], settings: settings, token: "test-only-not-a-real-token")
            check(false, "mock 429 throws")
        } catch let error as AgentError {
            if case .providerHTTP(let failure) = error {
                check(failure.status == 429, "AgentClient preserves HTTP status")
                check(failure.hasRateLimitHeaders, "AgentClient detects rate-limit headers")
                check(failure.errorType == "rate_limit_exceeded", "AgentClient parses metadata.error_type")
                check(failure.providerCode == nil, "AgentClient keeps missing provider_code nil")
                check(failure.rateLimitReset.map { abs($0.timeIntervalSince(fixedNow.addingTimeInterval(7200))) < 2 } ?? false, "AgentClient parses OpenRouter millisecond reset")
                check(failure.message.contains("Rate limit exceeded"), "AgentClient preserves readable error message")
            } else {
                check(false, "mock 429 throws AgentError.providerHTTP")
            }
        } catch {
            check(false, "mock 429 threw unexpected error: \(error)")
        }

        // Gemini retryDelay parsing from error body.
        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            let body = #"{"error":{"code":429,"message":"Quota exceeded","details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"17s"}]}}"#
            return (response, body.data(using: .utf8)!)
        }
        let googleSettings = AISettings(provider: .google, baseURL: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-2.5-flash")
        do {
            _ = try await client.complete(messages: [AgentMessage(role: .user, content: "hi")], settings: googleSettings, token: "test-only-not-a-real-token")
            check(false, "mock Gemini 429 throws")
        } catch let error as AgentError {
            if case .providerHTTP(let failure) = error {
                check(failure.retryAfter.map { abs($0.timeIntervalSinceNow - 17) < 3 } ?? false, "AgentClient parses Gemini retryDelay from body")
            } else {
                check(false, "mock Gemini 429 throws AgentError.providerHTTP")
            }
        } catch {
            check(false, "mock Gemini 429 threw unexpected error: \(error)")
        }

        // NVIDIA NIM uses streaming SSE so its edge proxy never drops long reasoning requests.
        var nvidiaBody: [String: Any] = [:]
        var nvidiaAccept = ""
        MockURLProtocol.handler = { request in
            nvidiaBody = (try? JSONSerialization.jsonObject(with: MockURLProtocol.body(of: request) ?? Data()) as? [String: Any]) ?? [:]
            nvidiaAccept = request.value(forHTTPHeaderField: "Accept") ?? ""
            let sse = [
                "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}",
                "data: {\"choices\":[{\"delta\":{\"content\":\"===FILE: App/A.swift===\\n\"}}]}",
                "data: {\"choices\":[{\"delta\":{\"content\":\"struct A {}\\n\"}}]}",
                "data: {\"choices\":[{\"delta\":{\"content\":\"===END FILE===\\n\"}}]}",
                "data: [DONE]",
                ""
            ].joined(separator: "\n\n").data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            return (response, sse)
        }
        let nvidiaSettings = AISettings(provider: .nvidia, baseURL: "https://integrate.api.nvidia.com/v1", model: "nvidia/nemotron-3.5-decision-8b")
        let nvidiaOutput = try await client.complete(messages: [AgentMessage(role: .user, content: "hello")], settings: nvidiaSettings, token: "test-only-not-a-real-token")
        check(nvidiaOutput == "===FILE: App/A.swift===\nstruct A {}\n===END FILE===\n", "AgentClient parses NVIDIA streaming SSE deltas into the final response")
        check((nvidiaBody["stream"] as? Bool) == true, "NVIDIA NIM requests enable stream:true")
        check(nvidiaAccept == "text/event-stream", "NVIDIA NIM requests ask for text/event-stream")

        // Non-NVIDIA providers keep the normal non-streaming JSON path.
        var deepSeekBody: [String: Any] = [:]
        MockURLProtocol.handler = { request in
            deepSeekBody = (try? JSONSerialization.jsonObject(with: MockURLProtocol.body(of: request) ?? Data()) as? [String: Any]) ?? [:]
            let json = "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"OK\"}}]}".data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, json)
        }
        let deepSeekSettings = AISettings(provider: .deepSeek, baseURL: "https://api.deepseek.com", model: "deepseek-flash")
        let deepSeekOutput = try await client.complete(messages: [AgentMessage(role: .user, content: "hello")], settings: deepSeekSettings, token: "test-only-not-a-real-token")
        check(deepSeekOutput == "OK", "AgentClient keeps normal JSON chat completions for non-NVIDIA providers")
        check(deepSeekBody["stream"] == nil, "non-NVIDIA providers are not forced to stream")

        // Timeout errors surface as a structured AgentError.timeout with provider/model/seconds.
        MockURLProtocol.handler = { _ in throw URLError(.timedOut) }
        do {
            _ = try await client.complete(messages: [AgentMessage(role: .user, content: "hello")], settings: deepSeekSettings, token: "test-only-not-a-real-token")
            check(false, "mock timeout throws")
        } catch let error as AgentError {
            if case .timeout(let info) = error {
                check(info.provider == "DeepSeek" && info.model == "deepseek-flash" && info.seconds > 0, "URLError.timedOut becomes AgentError.timeout with provider, model and timeout seconds")
                check(error.localizedDescription.contains("timed out") && error.localizedDescription.contains("DeepSeek/deepseek-flash"), "AgentError.timeout has a recognizable timeout message")
            } else {
                check(false, "URLError.timedOut throws AgentError.timeout")
            }
        } catch {
            check(false, "URLError.timedOut threw unexpected error: \(error)")
        }

        // End-to-end routing with a mock HTTP layer: same-provider quota failover,
        // cross-provider failover, and preflight skip of an already exhausted model.
        let sampleFiles = """
        ===FILE: App/ContentView.swift===
        import SwiftUI

        struct ContentView: View {
            var body: some View { Text("Quota test") }
        }
        ===END FILE===
        ===FILE: Models/Item.swift===
        import Foundation

        struct Item { let id: Int }
        ===END FILE===
        ===FILE: Views/ItemView.swift===
        import SwiftUI

        struct ItemView: View {
            var body: some View { Text("Item") }
        }
        ===END FILE===
        ===FILE: Store/ItemStore.swift===
        import Foundation
        import Observation

        @Observable final class ItemStore {
            var items: [Item] = []
        }
        ===END FILE===
        """
        let oracleModels = #"{"data":[{"id":"z-ai/free-a:free","name":"Free A","pricing":{"prompt":"0","completion":"0"}},{"id":"google/free-b:free","name":"Free B","pricing":{"prompt":"0","completion":"0"}},{"id":"openai/paid-x","name":"Paid X","pricing":{"prompt":"0.0001","completion":"0.0001"}}]}"#
        let googleModelsJSON = #"{"models":[{"name":"models/gemini-2.5-flash","displayName":"Gemini 2.5 Flash","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-2.5-pro","displayName":"Gemini 2.5 Pro","supportedGenerationMethods":["generateContent"]}]}"#
        let successOpenAI = String(decoding: try JSONSerialization.data(withJSONObject: [
            "choices": [["message": ["role": "assistant", "content": "<plan>\n- Build a polished test app\n- Use ContentView plus Models, Views, Components and Store files\n</plan>\n" + sampleFiles]]],
        ]), as: UTF8.self)
        let successGoogle = String(decoding: try JSONSerialization.data(withJSONObject: [
            "candidates": [["content": ["parts": [["text": sampleFiles]]]]],
        ]), as: UTF8.self)
        let recorder = MockRecorder()
        let mockSession: URLSession = {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [MockURLProtocol.self]
            return URLSession(configuration: config)
        }()
        MockURLProtocol.handler = { request in
            let url = request.url!
            let method = request.httpMethod ?? "GET"
            func response(_ status: Int, _ headers: [String: String] = [:], _ body: String) -> (HTTPURLResponse, Data) {
                var fields = ["Content-Type": "application/json"]
                headers.forEach { fields[$0.key] = $0.value }
                return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: fields)!, body.data(using: .utf8)!)
            }
            if url.host == "openrouter.ai" {
                if method == "GET", url.path.hasSuffix("/models") {
                    return response(200, [:], oracleModels)
                }
                if method == "POST", url.path.hasSuffix("/chat/completions") {
                    let json = (try? JSONSerialization.jsonObject(with: MockURLProtocol.body(of: request) ?? Data())) as? [String: Any]
                    let model = json?["model"] as? String ?? ""
                    recorder.chatRequests.append("openrouter:\(model)")
                    if recorder.scenario == "timeoutModel", model == "z-ai/free-a:free" {
                        throw URLError(.timedOut)
                    }
                    if recorder.scenario == "timeoutProvider", model.contains(":free") {
                        throw URLError(.timedOut)
                    }
                    if recorder.scenario == "cancelled", model == "z-ai/free-a:free" {
                        throw URLError(.cancelled)
                    }
                    if recorder.scenario == "providerFallback", model.contains(":free") {
                        let resetMS = Int((Date().addingTimeInterval(6 * 3600).timeIntervalSince1970 * 1000).rounded())
                        return response(429, [
                            "X-RateLimit-Limit": "50",
                            "X-RateLimit-Remaining": "0",
                            "X-RateLimit-Reset": "\(resetMS)",
                        ], #"{"error":{"code":429,"message":"Rate limit exceeded","metadata":{"error_type":"rate_limit_exceeded"}}}"#)
                    }
                    if recorder.scenario == "modelLevel", model == "z-ai/free-a:free" {
                        return response(429, ["Retry-After": "90"], #"{"error":{"code":429,"message":"Rate limit exceeded","metadata":{"error_type":"rate_limit_exceeded","provider_code":"openai"}}}"#)
                    }
                    return response(200, [:], successOpenAI)
                }
            }
            if url.host == "generativelanguage.googleapis.com" {
                if method == "GET", url.path.hasSuffix("/models") {
                    return response(200, [:], googleModelsJSON)
                }
                if method == "POST", url.path.contains(":generateContent") {
                    let model = url.path.replacingOccurrences(of: "/v1beta/models/", with: "").replacingOccurrences(of: ":generateContent", with: "")
                    recorder.chatRequests.append("google:\(model)")
                    return response(200, [:], successGoogle)
                }
            }
            return response(404, [:], #"{"error":{"message":"unexpected mock request"}}"#)
        }

        defer {
            AITokenStore.delete(account: AIProviderKind.openRouter.rawValue)
            AITokenStore.delete(account: AIProviderKind.google.rawValue)
            FreeQuotaStore.resetAll()
            FreeModelHealthStore.resetAll()
            FreeUsageStore.resetAll()
            PaidTierStore.clear()
            PaidTierStore.setAutoAfterFreeEnabled(false)
            FreeModelRouterStore.setFreeFirstEnabled(true)
            ModelCatalogCache.resetAll()
            for key in ["ai.freeModelRouter.v1", "ai.autoSwitchFreeModels.v1", "ai.crossProviderFreeModels.v1", "ai.freeModelsOnly.v1", "ai.freeFirstPool.v1", "ai.autoPaidAfterFree.v1", "ai.freeModelHealth.v1", "ai.freeUsage.v1", "ai.freeLLMCatalog.v1", "ai.freeRouterLastTask.v1"] {
                defaults.removeObject(forKey: key)
            }
        }

        // Task/prompt aware routing + speak selection store.
        do {
            check(AgentTaskClassifier.classify(prompt: "Build a habit tracker app", isEdit: false, isRepair: false) == .createApp, "new app prompt classifies as Create app")
            check(AgentTaskClassifier.classify(prompt: "Fix the compiler error in ContentView.swift", isEdit: true, isRepair: false) == .fixBuild, "edit prompt about compiler errors classifies as Fix build errors")
            check(AgentTaskClassifier.classify(prompt: "Add a dark mode switch", isEdit: true, isRepair: false) == .editApp, "ordinary edit prompt classifies as Edit app")
            check(AgentTaskClassifier.classify(prompt: "Rename the title label", isEdit: true, isRepair: false, isSmallEdit: true) == .helperPlan, "small localized edit classifies as Plan / small edit")
            check(AgentTaskClassifier.classify(prompt: "anything", isEdit: false, isRepair: true) == .fixBuild, "repair context classifies as Fix build errors")
            check(AgentTaskClassifier.classifyPrompt("Fix the build error in my app") == .fixBuild && AgentTaskClassifier.classifyPrompt("Build a SwiftUI weather app") == .createApp, "prompt-only classifier detects fix vs create")
            let fixCoder = FreeModelHealthStore.taskFit(provider: .openRouter, model: "deepseek/deepseek-r1:free", task: .fixBuild)
            let fixLight = FreeModelHealthStore.taskFit(provider: .openRouter, model: "some-flash:free", task: .fixBuild)
            check(fixCoder.fit > fixLight.fit, "fix-build task prefers reasoning/coding models over lightweight models")
            let helperLight = FreeModelHealthStore.taskFit(provider: .openRouter, model: "google/gemini-2.5-flash:free", task: .helperPlan)
            let helperHeavy = FreeModelHealthStore.taskFit(provider: .openRouter, model: "some/frontier-large:free", task: .helperPlan)
            check(helperLight.fit > helperHeavy.fit, "plan/small-edit task prefers fast lightweight models over heavy models")
            let imageFit = FreeModelHealthStore.taskFit(provider: .openRouter, model: "black-forest-labs/flux-1.1-pro", task: .createApp)
            check(imageFit.fit < 0.2 && imageFit.reason.contains("image-generation"), "image models are strongly demoted for coding tasks")
            let taskNow = Date()
            FreeModelHealthStore.resetAll()
            defer { FreeModelHealthStore.resetAll() }
            let taskFlash = FreeModelHealthStore.score(provider: .groq, model: "gemini-2.5-flash", task: .helperPlan, now: taskNow)
            let taskHeavy = FreeModelHealthStore.score(provider: .groq, model: "frontier-large", task: .helperPlan, now: taskNow)
            check(taskFlash.score > taskHeavy.score && taskFlash.taskFit > taskHeavy.taskFit, "task-aware score ranks a lightweight model above a heavy model for helper planning")
            let taskCoder = FreeModelHealthStore.score(provider: .groq, model: "deepseek-r1", task: .fixBuild, now: taskNow)
            let taskPlain = FreeModelHealthStore.score(provider: .groq, model: "random-model", task: .fixBuild, now: taskNow)
            check(taskCoder.score > taskPlain.score && taskCoder.taskFit > taskPlain.taskFit, "task-aware score ranks a reasoning/coding model above a generic model for build fixes")
            let neutral = FreeModelHealthStore.score(provider: .groq, model: "anything", now: taskNow)
            check(neutral.taskFit == 1.0, "general task keeps neutral task fit 1.0 for backwards-compatible scoring")
            FreeRouterTaskStore.resetAll()
            defer { FreeRouterTaskStore.resetAll() }
            FreeRouterTaskStore.record(task: .fixBuild, prompt: "Fix the compile error in ItemView.swift\nplease", provider: .groq, model: "deepseek-r1", fit: 1.32, fitReason: "reasoning", score: 0.91)
            let recorded = FreeRouterTaskStore.last
            check(recorded?.task == .fixBuild && recorded?.provider == "Groq" && recorded?.model == "deepseek-r1" && recorded?.promptSummary == "Fix the compile error in ItemView.swift please", "router task selection records task, model and prompt summary for the Router view")
        }

        // Persistent model-list cache + per-provider API key links.
        do {
            ModelCatalogCache.resetAll()
            defer { ModelCatalogCache.resetAll() }
            let cacheModel = ProviderModel(id: "z-ai/free-a:free", name: "Free A", isFree: true, category: .code)
            let nowCache = Date()
            ModelCatalogCache.save(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1/", models: [cacheModel], fetchedAt: nowCache, now: nowCache)
            let cacheURL = ModelCatalogCache.fileURL
            let cachePerms = (try? FileManager.default.attributesOfItem(atPath: cacheURL.path)[.posixPermissions] as? NSNumber)?.intValue
            check(FileManager.default.fileExists(atPath: cacheURL.path) && cachePerms == 0o600, "model cache is persisted owner-only (0600) in the isolated cache file")
            check(cacheURL.path.contains("iosba-model-cache-tests"), "command-line tests use a throwaway model cache file")
            let fresh = ModelCatalogCache.load(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", now: nowCache.addingTimeInterval(60))
            check(fresh?.models == [cacheModel] && fresh?.isStale == false, "model cache reads back provider models with category and free flag")
            let stale = ModelCatalogCache.load(provider: .openRouter, baseURL: "https://openrouter.ai/api/v1", now: nowCache.addingTimeInterval(ModelCatalogCache.maxAge + 60))
            check(stale?.isStale == true, "model cache marks entries stale after the sync age")
            check(ModelCatalogCache.load(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL) == nil, "model cache is keyed by provider and base URL")
            check(ModelCatalogCache.entryCount() == 1, "model cache stores one entry per provider/base URL")
            ModelCatalogCache.resetAll()
            check(ModelCatalogCache.entryCount() == 0, "model cache reset clears persisted entries")
        }

        do {
            let linkedProviders = AIProviderKind.allCases.filter { $0 != .custom }
            check(linkedProviders.allSatisfy { $0.apiKeyURL != nil }, "every provider has an API key page link")
            check(AIProviderKind.custom.apiKeyURL == nil, "Custom endpoint has no provider key page")
            check(AIProviderKind.openRouter.apiKeyURL?.absoluteString == "https://openrouter.ai/keys", "OpenRouter key link points to the official keys page")
            check(AIProviderKind.zro.apiKeyURL?.absoluteString == "https://zro.moonmath.ai/api-keys", "Zro key link points to its API keys page")
            check(AIProviderKind.ollamaCloud.apiKeyURL?.absoluteString == "https://ollama.com/settings/keys", "Ollama Cloud key link points to its settings keys page")
            check(AIProviderKind.modelScope.apiKeyURL?.absoluteString == "https://modelscope.cn/my/myaccesstoken", "ModelScope key link points to its access-token page")
            check(linkedProviders.allSatisfy { ($0.apiKeyURL?.scheme ?? "") == "https" && ($0.apiKeyURL?.host ?? "").isEmpty == false }, "all provider key links are valid https URLs")
        }

        // Model purpose labels: Code, Image and Other.
        do {
            check(ModelCatalog.classifyCategory(id: "gpt-4.1", name: "GPT-4.1", description: nil) == .code, "coding/text flagship models are labelled Code")
            check(ModelCatalog.classifyCategory(id: "qwen2.5-coder:32b", name: nil, description: nil) == .code, "coder-tuned models are labelled Code")
            check(ModelCatalog.classifyCategory(id: "black-forest-labs/flux-1.1-pro", name: nil, description: nil) == .image, "image generation models are labelled Image")
            check(ModelCatalog.classifyCategory(id: "dall-e-3", name: nil, description: nil) == .image && ModelCatalog.classifyCategory(id: "gemini-2.5-flash-image", name: nil, description: nil) == .image, "image model variants take precedence over chat-family names")
            check(ModelCatalog.classifyCategory(id: "llama-3.1-8b-instruct", name: nil, description: nil) == .code, "general instruct models are still coding-capable Code models")
            check(ModelCatalog.classifyCategory(id: "some-random-helper", name: "Mystery", description: nil) == .other, "unrecognized models fall into Other")
            check(ProviderModel(id: "x", name: nil, isFree: true, category: .image).category == .image && ProviderModel(id: "nilm", name: nil).category == .other, "ProviderModel carries the category with a safe Other default")
        }

        // FreeLLMAPI provider pack + free catalog budget parsing + free-only filtering.
        do {
            check(AIProviderKind.allCases.count >= 90, "all FreeLLMAPI chat providers are included in the provider list")
            check(AIProviderKind.electronHub.supportsFreeTierFallback && AIProviderKind.electronHub.isFreeLLMAPIProvider && AIProviderKind.electronHub.defaultBaseURL == "https://api.electronhub.ai/v1", "FreeLLMAPI providers carry base URL and free-tier metadata")
            check(AIProviderKind.kilo.isKeylessProvider && !AIProviderKind.kilo.requiresKey && AIProviderKind.ovhAI.isKeylessProvider && !AIProviderKind.ovhAI.requiresKey, "keyless FreeLLMAPI gateways work without an API key")
            check(AIProviderKind.aiHorde.anonymousToken == "0000000000" && !AIProviderKind.aiHorde.requiresKey, "AI Horde uses an anonymous key when no saved key exists")
            check(AIProviderKind.routeway.extraRequestHeaders["User-Agent"]?.contains("Mozilla") == true && AIProviderKind.meldport.extraRequestHeaders["X-Meldport-Funding"] == "promo", "gateway-specific required headers are included")
            check(FreeLLMCatalogStore.parseBudgetLabel("~3M") == 3_000_000 && FreeLLMCatalogStore.parseBudgetLabel("~50-100M") == 100_000_000, "catalog budget parser handles monthly magnitudes and ranges")
            check(FreeLLMCatalogStore.parseBudgetLabel("free · 500K tokens/day · 5,000 req/day") == 15_000_000, "catalog budget parser converts daily token caps to monthly (×30)")
            check(FreeLLMCatalogStore.parseBudgetLabel("free · 40 RPM") == nil && FreeLLMCatalogStore.parseBudgetLabel("$0.25/week") == nil && FreeLLMCatalogStore.parseBudgetLabel("5,000 requests/month") == nil, "catalog budget parser ignores request counts and credit labels")
        }

        do {
            let doc = FreeCatalogDoc(
                version: "test-2026.12",
                generatedAt: "2026-12-19T00:00:00Z",
                tier: "monthly",
                platforms: [FreeCatalogPlatform(id: "electronhub", name: "ElectronHub")],
                models: [
                    FreeCatalogModel(platform: "electronhub", modelId: "free/model:free", displayName: "Free Model", intelligenceRank: 10, speedRank: 5, sizeLabel: "Large", limits: FreeCatalogLimits(rpm: 20, rpd: nil, tpm: nil, tpd: nil), monthlyTokenBudget: "~3M", contextWindow: 128000, enabled: true, supportsVision: false, supportsTools: true, premiumSince: nil),
                    FreeCatalogModel(platform: "electronhub", modelId: "paid/model", displayName: "Paid Model", intelligenceRank: 20, speedRank: 5, sizeLabel: "Large", limits: nil, monthlyTokenBudget: "~30M", contextWindow: 128000, enabled: true, supportsVision: false, supportsTools: true, premiumSince: nil),
                ]
            )
            FreeLLMCatalogStore.save(doc)
            let savedCatalogHandler = MockURLProtocol.handler
            defer { MockURLProtocol.handler = savedCatalogHandler; FreeLLMCatalogStore.resetAll(); FreeModelHealthStore.resetAll() }
            let freeIDs = FreeLLMCatalogStore.freeModelIDs(for: .electronHub) ?? []
            check(freeIDs == ["free/model:free", "paid/model"], "catalog free model IDs are mapped to the Swift provider")
            check(FreeLLMCatalogStore.estimatedMonthlyTokens(for: .electronHub) == 33_000_000, "catalog monthly budgets feed the provider headroom estimate")
            check(FreeTierBudget.estimatedMonthlyTokens(for: .electronHub) == 33_000_000, "FreeTierBudget prefers the FreeLLMAPI catalog budget over static fallbacks")
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [MockURLProtocol.self]
            let session = URLSession(configuration: cfg)
            MockURLProtocol.handler = { request in
                let body = #"{"data":[{"id":"free/model:free"},{"id":"paid/model"},{"id":"other/model"}]}"#
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, body.data(using: .utf8)!)
            }
            let listed = try await ModelCatalog.fetchModels(settings: AISettings(provider: .electronHub, baseURL: AIProviderKind.electronHub.defaultBaseURL, model: ""), token: "synthetic-electronhub", session: session)
            // Both catalog IDs are free catalog rows; a model outside the catalog is not marked free.
            check(listed.first(where: { $0.id == "free/model:free" })?.isFree == true && listed.first(where: { $0.id == "paid/model" })?.isFree == true && listed.first(where: { $0.id == "other/model" })?.isFree == false, "only catalog-listed free models are marked free for a catalog-managed provider")
            check(HelperModelResolver.looksFree(provider: .electronHub, model: "free/model:free", routing: AgentRoutingPlan(enabled: true, routerModels: [], crossProviderEnabled: true)), "catalog free models are accepted by the helper resolver")
            check(!HelperModelResolver.looksFree(provider: .electronHub, model: "other/model", routing: AgentRoutingPlan(enabled: true, routerModels: [], crossProviderEnabled: true)), "models outside the free catalog are not treated as free")
        }

        // Durable usage ledger: persisted file, lifetime totals and monthly history across month rollover/restart.
        do {
            FreeUsageStore.resetAll()
            defer { FreeUsageStore.resetAll() }
            var ucal = Calendar(identifier: .gregorian)
            ucal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            let novDate = ucal.date(from: DateComponents(year: 2026, month: 11, day: 15)) ?? Date()
            let decDate = ucal.date(from: DateComponents(year: 2026, month: 12, day: 15)) ?? Date()
            _ = FreeUsageStore.recordUsage(provider: .google, model: "gemini-2.5-flash", promptChars: 400, responseChars: 400, now: novDate)
            _ = FreeUsageStore.recordUsage(provider: .groq, model: "llama-3.3-70b", promptChars: 400, responseChars: 0, now: novDate)
            let usageURL = FreeUsageStore.ledgerFileURL
            let perms = (try? FileManager.default.attributesOfItem(atPath: usageURL.path)[.posixPermissions] as? NSNumber)?.intValue
            check(FileManager.default.fileExists(atPath: usageURL.path), "usage ledger is persisted to its JSON file")
            check(perms == 0o600, "usage ledger file is owner-only (0600)")
            check(FreeUsageStore.usedTokens(provider: .google, now: novDate) == 200 && FreeUsageStore.lifetimeTokens(provider: .google, now: novDate) == 200, "usage is tracked per provider and in lifetime totals")
            check(FreeUsageStore.usedTokens(provider: .google, now: decDate) == 0, "monthly usage resets after the UTC month rolls over")
            check(FreeUsageStore.lifetimeTokens(provider: .google, now: decDate) == 200 && FreeUsageStore.lifetimeTotalTokens(now: decDate) == 301, "lifetime usage survives month rollover")
            _ = FreeUsageStore.recordUsage(provider: .google, model: "gemini-2.5-flash", promptChars: 800, responseChars: 0, now: decDate)
            let monthly = FreeUsageStore.monthlyTotals(months: 3, now: decDate)
            let nov = monthly.first(where: { $0.key == "2026-11" })
            let dec = monthly.first(where: { $0.key == "2026-12" })
            check(nov?.tokens == 301 && nov?.requests == 2 && dec?.tokens == 201 && dec?.requests == 1, "monthly history archives the finished month and includes the current month")
            check(FreeUsageStore.lifetimeTotalTokens(now: decDate) == 502 && FreeUsageStore.lifetimeRequests(now: decDate) == 3, "all-time tokens and requests accumulate across months")
            check(FreeUsageStore.bootstrap(now: decDate) == 502, "bootstrap loads persisted lifetime usage from disk (app restart / app creation)")
            check(FreeUsageStore.lastUpdatedAt(now: decDate) == decDate && FreeUsageStore.firstUsedAt(now: decDate) == novDate, "ledger records first-used and last-updated timestamps")
            check(FreeUsageStore.lifetimeRequests(provider: .google, now: decDate) == 2 && FreeUsageStore.lifetimeRequests(provider: .groq, now: decDate) == 1, "per-provider lifetime request counts persist")
        }

        // Free-first smart router: health scores, penalties, decay, monthly usage headroom and priority tie-break.
        do {
            FreeModelHealthStore.resetAll()
            FreeUsageStore.resetAll()
            defer { FreeModelHealthStore.resetAll(); FreeUsageStore.resetAll() }
            let hNow = Date(timeIntervalSince1970: 1_800_000_000)
            let untried = FreeModelHealthStore.score(provider: .groq, model: "model-a", now: hNow)
            check(abs(untried.score - 0.5) < 0.001 && untried.samples == 0, "untried free model has a neutral prior score")
            FreeModelHealthStore.recordSuccess(provider: .groq, model: "model-a", latencySeconds: 2.0, now: hNow)
            let fast = FreeModelHealthStore.score(provider: .groq, model: "model-a", now: hNow)
            check(fast.score > untried.score && fast.reliability > 0.5 && fast.averageLatency == 2.0, "a fast successful model scores above an untried model")
            FreeModelHealthStore.recordFailure(provider: .groq, model: "model-b", error: URLError(.timedOut), now: hNow)
            let failed = FreeModelHealthStore.score(provider: .groq, model: "model-b", now: hNow)
            check(failed.score < untried.score && failed.rateLimit < 1.0, "a failed model is penalized and demoted below an untried model")
            FreeModelHealthStore.recordFailure(provider: .groq, model: "model-c", error: AgentError.providerHTTP(ProviderHTTPError(status: 429, message: "rate limit", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "rate limit")), now: hNow)
            let limited = FreeModelHealthStore.score(provider: .groq, model: "model-c", now: hNow)
            check(limited.penalty >= 3.0 && limited.rateLimit < failed.rateLimit, "429 failure applies a heavier health penalty than a plain timeout")
            let decayed = FreeModelHealthStore.score(provider: .groq, model: "model-c", now: hNow.addingTimeInterval(10 * 60))
            check(decayed.penalty == 0.0 && abs(decayed.rateLimit - 1.0) < 0.0001, "health penalties decay over time")
            let sorted = FreeModelHealthStore.sortCandidates(
                [(provider: AIProviderKind.groq, model: "model-a", priority: 2), (provider: AIProviderKind.groq, model: "model-b", priority: 0), (provider: AIProviderKind.groq, model: "model-c", priority: 1)],
                provider: { $0.provider }, model: { $0.model }, priority: { $0.priority }, now: hNow
            )
            check(sorted.first?.model == "model-a" && sorted.last?.model == "model-c", "smart routing ranks healthy models above failed/rate-limited ones")
            check(FreeUsageStore.recordUsage(provider: .google, model: "gemini-2.5-flash", promptChars: 400, responseChars: 400, now: hNow) == 200, "usage meter estimates tokens from prompt and response length")
            check(FreeUsageStore.usedTokens(provider: .google, now: hNow) == 200, "monthly free usage is tracked per provider")
            _ = FreeUsageStore.recordUsage(provider: .google, model: "gemini-2.5-flash", promptChars: 1_600_000_000, responseChars: 0, now: hNow)
            let headroom = FreeUsageStore.headroomFactor(provider: .google, now: hNow)
            check(headroom < 1.0 && headroom >= 0.35, "monthly free-token headroom demotes a nearly spent provider but keeps a floor")
            let p0 = FreeModelHealthStore.score(provider: .google, model: "gemini-2.5-flash", now: hNow)
            check(p0.headroom < 1.0 && p0.score < FreeModelHealthStore.score(provider: .groq, model: "model-a", now: hNow).score, "headroom guardrail lowers a nearly spent model's overall score")
            let resetAfterMonth = hNow.addingTimeInterval(40 * 86_400)
            check(FreeUsageStore.usedTokens(provider: .google, now: resetAfterMonth) == 0, "monthly usage resets when the month changes")
        }

        // Free-first pool: a paid selected model tries the free pool first.
        do {
            FreeQuotaStore.resetAll()
            FreeModelHealthStore.resetAll()
            FreeModelRouterStore.setEnabled(true)
            FreeModelRouterStore.setCrossProviderEnabled(false)
            FreeModelRouterStore.setFreeFirstEnabled(true)
            FreeModelRouterStore.saveRoutes(["z-ai/free-a:free", "google/free-b:free"], for: .openRouter)
            recorder.scenario = "normal"
            recorder.chatRequests = []
            let poolLog = TestLog()
            let paidPrimary = AISettings(provider: .openRouter, baseURL: AIProviderKind.openRouter.defaultBaseURL, model: "openai/paid-x")
            let poolFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "FreeFirst"),
                prompt: "Build a tiny test app",
                settings: paidPrimary,
                token: "synthetic-test-key-openrouter",
                skills: [],
                session: mockSession,
                onOutput: { line in poolLog.append(line) }
            )
            check(poolFiles.count == 4, "free-first pool returns files from a free model")
            check(recorder.chatRequests == ["openrouter:z-ai/free-a:free"], "paid selected primary is not called while a free pool model is available")
            check(poolLog.contains("Router: free-first pool selected OpenRouter · z-ai/free-a:free before paid primary OpenRouter · openai/paid-x."), "free-first pool selection before a paid primary is logged")
            check(poolLog.contains("Router: smart free pool ranked"), "smart free pool ranking is logged")
            check(poolLog.contains("recorded success for OpenRouter/z-ai/free-a:free"), "health and estimated token usage are recorded on success")
        }

        // Paid models always require approval; even an old auto-paid preference cannot bypass the prompt.
        do {
            FreeQuotaStore.resetAll()
            FreeModelHealthStore.resetAll()
            FreeUsageStore.resetAll()
            PaidTierStore.clear()
            PaidTierStore.add(provider: .openRouter, model: "openai/paid-x")
            PaidTierStore.setAutoAfterFreeEnabled(true)
            defer { PaidTierStore.setAutoAfterFreeEnabled(false); PaidTierStore.clear() }
            FreeModelRouterStore.setEnabled(true)
            FreeModelRouterStore.setCrossProviderEnabled(false)
            FreeModelRouterStore.setFreeFirstEnabled(true)
            FreeModelRouterStore.saveRoutes(["z-ai/free-a:free"], for: .openRouter)
            recorder.scenario = "providerFallback"
            recorder.chatRequests = []
            var approvalPrompts = 0
            var approvalOptions: [PaidTierOption] = []
            let approvalLog = TestLog()
            let autoPaidSettings = AISettings(provider: .openRouter, baseURL: AIProviderKind.openRouter.defaultBaseURL, model: "z-ai/free-a:free")
            let autoPaidFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "AutoPaid"),
                prompt: "Build a tiny test app",
                settings: autoPaidSettings,
                token: "synthetic-test-key-openrouter",
                skills: [],
                session: mockSession,
                paidTierConsent: { prompt in
                    approvalPrompts += 1
                    approvalOptions = prompt.options
                    return prompt.options.first
                },
                onOutput: { line in approvalLog.append(line) }
            )
            check(autoPaidFiles.count == 4 && approvalPrompts == 1, "paid models always require an approval prompt, even when the old auto-paid preference is on")
            check(approvalOptions.contains(where: { $0.provider == .openRouter && $0.model == "openai/paid-x" }), "paid approval prompt offers the configured paid tier")
            check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:openai/paid-x"], "paid tier is called only after free tokens are exhausted and the user approves")
            check(approvalLog.contains("approval always required"), "paid approval requirement is logged")
            recorder.scenario = "normal"
        }

        // A paid selected primary model is not silently used: free-first pool runs first, then approval is required.
        do {
            FreeQuotaStore.resetAll()
            FreeModelHealthStore.resetAll()
            FreeUsageStore.resetAll()
            PaidTierStore.clear()
            FreeModelRouterStore.setEnabled(true)
            FreeModelRouterStore.setCrossProviderEnabled(false)
            FreeModelRouterStore.setFreeFirstEnabled(true)
            FreeModelRouterStore.saveRoutes(["z-ai/free-a:free", "google/free-b:free"], for: .openRouter)
            recorder.scenario = "providerFallback"
            recorder.chatRequests = []
            var selectedPrompts = 0
            var selectedOptions: [PaidTierOption] = []
            let selectedLog = TestLog()
            let selectedPaidSettings = AISettings(provider: .openRouter, baseURL: AIProviderKind.openRouter.defaultBaseURL, model: "openai/paid-x")
            let selectedPaidFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "PaidSelected"),
                prompt: "Build a tiny test app",
                settings: selectedPaidSettings,
                token: "synthetic-test-key-openrouter",
                skills: [],
                session: mockSession,
                paidTierConsent: { prompt in
                    selectedPrompts += 1
                    selectedOptions = prompt.options
                    return prompt.options.first
                },
                onOutput: { line in selectedLog.append(line) }
            )
            check(selectedPaidFiles.count == 4 && selectedPrompts == 1, "a paid selected primary model requires approval after free models fail")
            check(selectedOptions.first?.provider == .openRouter && selectedOptions.first?.model == "openai/paid-x" && selectedOptions.first?.note.contains("requires your approval") == true, "paid approval prompt lists the selected paid primary model first with a clear approval note")
            check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:openai/paid-x"], "paid selected model is only called after every free candidate is exhausted (provider-wide 429 skips other free models) and the user approves")
            check(selectedLog.contains("approval always required") && selectedLog.contains("(paid, user approved)"), "paid selected-model approval flow is logged")
            recorder.scenario = "normal"
        }

        // A) Model-level upstream 429 switches to the next free model on the same provider.
        FreeQuotaStore.resetAll()
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(false)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free", "google/free-b:free"], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        recorder.scenario = "modelLevel"
        recorder.chatRequests = []
        let modelLog = TestLog()
        let modelSettings = AISettings(provider: .openRouter, baseURL: AIProviderKind.openRouter.defaultBaseURL, model: "z-ai/free-a:free")
        let modelFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            onOutput: { line in modelLog.append(line) }
        )
        check(modelFiles.count == 4, "same-provider quota failover returns the next model's files")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:google/free-b:free"], "model-level 429 tries the next free model on the same provider")
        check(modelLog.contains("Free quota: OpenRouter · z-ai/free-a:free"), "model-level quota failure is logged")
        check(modelLog.contains("switching from OpenRouter · z-ai/free-a:free to OpenRouter · google/free-b:free"), "switch from failed free model to next free model is logged")
        check(modelLog.contains("Agent plan:") && modelLog.contains("Build a polished test app"), "agent plan block is parsed and logged in Agent output")
        check(modelLog.contains("Swift syntax check passed for 4 files."), "generated Swift files pass the swiftc -parse syntax check")
        check(CodingAgent.extractPlan(from: "<plan>\n- Screens\n* Model\n</plan>body") == ["Screens", "Model"], "plan extraction strips bullets and returns plan items")
        check(modelLog.contains("completed with OpenRouter · google/free-b:free"), "successful fallback model is reported")
        check(FreeQuotaStore.exhaustion(provider: .openRouter, model: "z-ai/free-a:free", isFree: true) != nil, "failed free model stays marked with no free tokens icon")
        check(FreeQuotaStore.exhaustion(provider: .openRouter, model: "google/free-b:free", isFree: true) == nil, "working free model is not marked")

        // T1) Network timeout: mark the timed-out model with a 5m cooldown and retry the next free model in the router.
        FreeQuotaStore.resetAll()
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(false)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free", "google/free-b:free"], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        recorder.scenario = "timeoutModel"
        recorder.chatRequests = []
        let timeoutLog = TestLog()
        let timeoutFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            onOutput: { line in timeoutLog.append(line) }
        )
        check(timeoutFiles.count == 4, "timeout failover returns files from the next free model")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:google/free-b:free"], "timeout automatically retries the next free model in the router")
        check(timeoutLog.contains("Timeout from OpenRouter/z-ai/free-a:free — marking 5m cooldown and switching to next route…"), "timeout failover is logged clearly in the Live agent output")
        check(timeoutLog.contains("switching from OpenRouter · z-ai/free-a:free to OpenRouter · google/free-b:free"), "switch to the next free model after timeout is logged")
        let timeoutCooldown = FreeQuotaStore.exhaustion(provider: .openRouter, model: "z-ai/free-a:free", isFree: true)
        check(timeoutCooldown?.kind == .timeout && timeoutCooldown?.scope == .model, "timed-out free model gets a temporary model-level cooldown")
        check(timeoutCooldown.map { abs($0.until.timeIntervalSince($0.detectedAt) - 300) < 1 } ?? false, "timeout cooldown is about 5 minutes")
        check(FreeQuotaStore.providerExhaustion(provider: .openRouter) == nil, "timeout does not exhaust the whole OpenRouter free pool")

        // T2) Timeout on every same-provider free model rolls over to cross-provider free fallback (Google Gemini).
        FreeQuotaStore.resetAll()
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(true)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free", "google/free-b:free"], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        AITokenStore.save("synthetic-test-key-google", account: AIProviderKind.google.rawValue)
        recorder.scenario = "timeoutProvider"
        recorder.chatRequests = []
        let timeoutCrossLog = TestLog()
        let timeoutCrossFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            onOutput: { line in timeoutCrossLog.append(line) }
        )
        check(timeoutCrossFiles.count == 4, "cross-provider free fallback returns Google Gemini files after timeouts")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:google/free-b:free", "google:gemini-2.5-flash"], "timeouts try the next free model then the cross-provider free candidate")
        check(timeoutCrossLog.contains("Timeout from OpenRouter/z-ai/free-a:free — marking 5m cooldown and switching to next route…"), "first timeout is logged clearly")
        check(timeoutCrossLog.contains("Timeout from OpenRouter/google/free-b:free — marking 5m cooldown and switching to next route…"), "second timeout is logged clearly")
        check(timeoutCrossLog.contains("switching from OpenRouter · google/free-b:free to Google Gemini · gemini-2.5-flash"), "cross-provider switch after timeout is logged")
        check(timeoutCrossLog.contains("completed with Google Gemini · gemini-2.5-flash"), "completion on the cross-provider fallback is reported")
        check(FreeQuotaStore.exhaustion(provider: .openRouter, model: "z-ai/free-a:free", isFree: true)?.kind == .timeout, "first timed-out model stays on temporary cooldown")
        check(FreeQuotaStore.exhaustion(provider: .openRouter, model: "google/free-b:free", isFree: true)?.kind == .timeout, "second timed-out model stays on temporary cooldown")
        check(FreeQuotaStore.providerExhaustion(provider: .openRouter) == nil, "repeated timeouts remain model-level, not provider-wide")

        // T3) User Stop/cancellation: a cancelled request stops immediately without quota switching/failover.
        FreeQuotaStore.resetAll()
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(true)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free", "google/free-b:free"], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        AITokenStore.save("synthetic-test-key-google", account: AIProviderKind.google.rawValue)
        recorder.scenario = "cancelled"
        recorder.chatRequests = []
        let stopCancelLog = TestLog()
        do {
            _ = try await CodingAgent.generate(
                request: NewProjectRequest(name: "QuotaTest"),
                prompt: "Build a tiny test app",
                settings: modelSettings,
                token: "synthetic-test-key-openrouter",
                skills: [],
                session: mockSession,
                onOutput: { line in stopCancelLog.append(line) }
            )
            check(false, "cancelled request should throw CancellationError")
        } catch is CancellationError {
            check(true, "cancelled request throws CancellationError")
        } catch {
            check(false, "cancelled request threw unexpected error: \(error)")
        }
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free"], "cancelled request stops immediately without switching to another free or cross-provider model")
        check(stopCancelLog.contains("Stopped by user"), "cancelled request logs that it was stopped by the user")
        check(FreeQuotaStore.exhaustion(provider: .openRouter, model: "z-ai/free-a:free", isFree: true) == nil, "cancelled request does not mark a timeout/quota cooldown")

        // D) With no router configured, a free model failure discovers the next free model automatically.
        FreeQuotaStore.resetAll()
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(false)
        FreeModelRouterStore.saveRoutes([], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        recorder.scenario = "modelLevel"
        recorder.chatRequests = []
        let autoLog = TestLog()
        let autoFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            onOutput: { line in autoLog.append(line) }
        )
        check(autoFiles.count == 4, "automatic same-provider discovery returns files without a configured router")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:google/free-b:free"], "empty router auto-discovers the next free OpenRouter model")
        check(autoLog.contains("discovering free-tier models on OpenRouter"), "automatic same-provider discovery is logged")

        // B) OpenRouter's shared free pool is exhausted: switch to Google Gemini.
        FreeQuotaStore.resetAll()
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(true)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free", "google/free-b:free"], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        AITokenStore.save("synthetic-test-key-google", account: AIProviderKind.google.rawValue)
        recorder.scenario = "providerFallback"
        recorder.chatRequests = []
        let providerLog = TestLog()
        let providerFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            onOutput: { line in providerLog.append(line) }
        )
        check(providerFiles.count == 4, "cross-provider free fallback returns Google Gemini files")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "google:gemini-2.5-flash"], "OpenRouter pool exhaustion skips other OpenRouter free models and calls Google Gemini")
        check(providerLog.contains("cross-provider fallback ready — Google Gemini"), "cross-provider fallback provider is announced")
        check(providerLog.contains("Free quota: OpenRouter free pool"), "OpenRouter shared pool exhaustion is logged")
        check(providerLog.contains("skipping OpenRouter · google/free-b:free"), "other OpenRouter free models are skipped after pool exhaustion")
        check(providerLog.contains("Google Gemini free candidates: gemini-2.5-flash"), "cross-provider free candidate discovery is logged")
        check(providerLog.contains("switching from OpenRouter · z-ai/free-a:free to Google Gemini · gemini-2.5-flash"), "switch to another provider is logged")
        check(providerLog.contains("completed with Google Gemini · gemini-2.5-flash"), "completion on another provider is reported")
        check(FreeQuotaStore.providerExhaustion(provider: .openRouter) != nil, "OpenRouter provider pool is marked as no free tokens")
        check(FreeQuotaStore.exhaustion(provider: .openRouter, model: "z-ai/free-a:free", isFree: true)?.scope == .provider, "warning icon state applies to OpenRouter free models")

        // C) A later run skips the already-exhausted selected model before making a request.
        recorder.chatRequests = []
        let preflightLog = TestLog()
        let preflightFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            onOutput: { line in preflightLog.append(line) }
        )
        check(preflightFiles.count == 4, "preflight skip still returns files from a provider with free tokens")
        check(!recorder.chatRequests.contains("openrouter:z-ai/free-a:free") && !recorder.chatRequests.contains("openrouter:google/free-b:free"), "preflight skip does not call an exhausted OpenRouter model")
        check(recorder.chatRequests == ["google:gemini-2.5-flash"], "preflight skip goes straight to the fallback provider free model")
        check(preflightLog.contains("Free quota: OpenRouter · z-ai/free-a:free"), "preflight skip reports the selected model's no-free-tokens state")
        check(preflightLog.contains("switching from OpenRouter · z-ai/free-a:free to Google Gemini · gemini-2.5-flash"), "preflight skip logs the switch to the fallback provider")

        // Paid tiers: when every free tier is unavailable, ask permission and which provider/model to use.
        FreeQuotaStore.resetAll()
        PaidTierStore.clear()
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(true)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free"], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        AITokenStore.delete(account: AIProviderKind.google.rawValue)
        recorder.scenario = "providerFallback"
        recorder.chatRequests = []
        let paidLog = TestLog()
        var paidPrompts: [PaidTierPrompt] = []
        let paidFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            paidTierConsent: { prompt in
                paidPrompts.append(prompt)
                return prompt.options.first(where: { $0.provider == .openRouter && $0.model == "openai/paid-x" })
            },
            onOutput: { line in paidLog.append(line) }
        )
        check(paidFiles.count == 4, "paid-tier continuation returns files from the chosen paid model")
        check(paidPrompts.count == 1, "paid tier alert callback fires once when all free tiers are exhausted")
        check(paidPrompts.first?.options.contains(where: { $0.provider == .openRouter && $0.model == "openai/paid-x" }) == true, "paid tier options include paid models for the saved provider")
        check(paidPrompts.first?.options.contains(where: { $0.model.hasSuffix(":free") }) == false, "paid tier options exclude free models")
        check(paidPrompts.first?.options.allSatisfy { $0.provider == .openRouter } == true, "paid tier options list providers with saved API keys")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:openai/paid-x"], "paid-tier choice retries with the selected paid provider/model")
        check(paidLog.contains("Paid tiers: asking permission"), "paid tier permission request is logged")
        check(paidLog.contains("Paid tiers: user allowed paid use — continuing with OpenRouter · openai/paid-x."), "paid tier approval is logged")
        check(paidLog.contains("(paid, user approved)"), "paid switch is logged")
        check(FreeQuotaStore.providerExhaustion(provider: .openRouter) != nil, "paid-tier success does not clear the free-pool no-free-tokens mark")

        // Paid tiers: cancel must not call a paid model and must stop with a clear error.
        FreeQuotaStore.resetAll()
        recorder.chatRequests = []
        let cancelLog = TestLog()
        var cancelPrompts = 0
        var cancelThrew = false
        do {
            _ = try await CodingAgent.generate(
                request: NewProjectRequest(name: "QuotaTest"),
                prompt: "Build a tiny test app",
                settings: modelSettings,
                token: "synthetic-test-key-openrouter",
                skills: [],
                session: mockSession,
                paidTierConsent: { _ in cancelPrompts += 1; return nil },
                onOutput: { line in cancelLog.append(line) }
            )
        } catch {
            cancelThrew = true
            check(error.localizedDescription.contains("out of free tokens"), "cancelled paid-tier continuation reports free tiers out of tokens")
        }
        check(cancelThrew && cancelPrompts == 1, "paid tier alert is asked once and cancellation stops the run")
        check(!recorder.chatRequests.contains("openrouter:openai/paid-x"), "cancelled paid tier does not call a paid model")
        check(cancelLog.contains("Paid tiers: not allowed"), "paid tier cancellation is logged")

        // Configured paid tiers store: multiple paid provider/model entries, ordering, dedupe and validation.
        PaidTierStore.clear()
        check(PaidTierStore.load().isEmpty, "paid tier store starts empty")
        let paidA = PaidTierStore.add(provider: .openRouter, model: "openai/paid-x")
        let paidB = PaidTierStore.add(provider: .google, model: "gemini-2.5-pro")
        check(paidA != nil && paidB != nil && PaidTierStore.load().map(\.label) == ["OpenRouter · openai/paid-x", "Google Gemini · gemini-2.5-pro"], "multiple paid tiers can be added and are listed in order")
        check(PaidTierStore.add(provider: .openRouter, model: "openai/paid-x") == nil, "duplicate paid tiers are rejected")
        check(PaidTierStore.add(provider: .openRouter, model: "  ") == nil && PaidTierStore.add(provider: .custom, model: "my-model") == nil, "empty models and custom provider cannot be added as paid tiers")
        check(defaults.data(forKey: PaidTierStore.storageKey) != nil, "paid tier list is stored as JSON Data")
        PaidTierStore.move(from: 0, to: 1)
        check(PaidTierStore.load().map(\.label) == ["Google Gemini · gemini-2.5-pro", "OpenRouter · openai/paid-x"], "paid tiers can be reordered")
        if let firstPaid = PaidTierStore.load().first {
            PaidTierStore.remove(id: firstPaid.id)
        }
        check(PaidTierStore.load().map(\.model) == ["openai/paid-x"], "paid tiers can be removed")
        PaidTierStore.clear()

        // Before asking for paid tiers, other free-tier providers (including Gemini) are checked even when cross-provider auto-switch is off.
        FreeQuotaStore.resetAll()
        PaidTierStore.clear()
        PaidTierStore.add(provider: .openRouter, model: "openai/paid-x")
        PaidTierStore.add(provider: .google, model: "gemini-2.5-pro")
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(false)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free"], for: .openRouter)
        AITokenStore.save("synthetic-test-key-openrouter", account: AIProviderKind.openRouter.rawValue)
        AITokenStore.save("synthetic-test-key-google", account: AIProviderKind.google.rawValue)
        let tokenAccounts = AITokenStore.accountsWithTokens()
        check(tokenAccounts.contains(AIProviderKind.google.rawValue) && tokenAccounts.contains(AIProviderKind.openRouter.rawValue) && AITokenStore.hasToken(account: AIProviderKind.google.rawValue), "provider selection reads the protected token file accounts")
        recorder.scenario = "providerFallback"
        recorder.chatRequests = []
        var freeBeforePaidPrompts = 0
        let freeBeforePaidLog = TestLog()
        let freeBeforePaidFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            paidTierConsent: { _ in freeBeforePaidPrompts += 1; return nil },
            onOutput: { line in freeBeforePaidLog.append(line) }
        )
        check(freeBeforePaidFiles.count == 4, "free fallback to Gemini returns files before any paid tier is used")
        check(freeBeforePaidPrompts == 0, "no paid-tier prompt is shown while another provider still has free tokens")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "google:gemini-2.5-flash"], "Google Gemini free tier is tried before paid tiers")
        check(freeBeforePaidLog.contains("checking other providers with free tiers before considering a paid tier"), "free-provider sweep before paid is logged")

        // Configured paid tiers: the picker offers multiple configured tiers in order and skips tiers without a saved key.
        FreeQuotaStore.resetAll()
        PaidTierStore.clear()
        PaidTierStore.add(provider: .openRouter, model: "openai/paid-x")
        PaidTierStore.add(provider: .google, model: "gemini-2.5-pro")
        PaidTierStore.add(provider: .openRouter, model: "openai/paid-y")
        AITokenStore.delete(account: AIProviderKind.google.rawValue)
        FreeModelRouterStore.setEnabled(true)
        FreeModelRouterStore.setCrossProviderEnabled(false)
        FreeModelRouterStore.saveRoutes(["z-ai/free-a:free"], for: .openRouter)
        recorder.scenario = "providerFallback"
        recorder.chatRequests = []
        let configuredLog = TestLog()
        var configuredPrompts: [PaidTierPrompt] = []
        let configuredFiles = try await CodingAgent.generate(
            request: NewProjectRequest(name: "QuotaTest"),
            prompt: "Build a tiny test app",
            settings: modelSettings,
            token: "synthetic-test-key-openrouter",
            skills: [],
            session: mockSession,
            paidTierConsent: { prompt in
                configuredPrompts.append(prompt)
                return prompt.options.first(where: { $0.model == "openai/paid-y" })
            },
            onOutput: { line in configuredLog.append(line) }
        )
        check(configuredFiles.count == 4, "configured paid tier continuation returns files")
        check(configuredPrompts.count == 1, "configured paid tier picker is shown once after free tiers are exhausted")
        check(configuredPrompts.first?.options.map(\.model) == ["openai/paid-x", "openai/paid-y"], "paid picker offers multiple configured paid tiers in their saved order")
        check(configuredPrompts.first?.options.allSatisfy { $0.note == "Configured paid tier in AI Settings" } == true, "configured paid tier options are marked as configured")
        check(configuredLog.contains("skipping Google Gemini · gemini-2.5-pro"), "configured paid tier without a saved API key is skipped with a log")
        check(recorder.chatRequests == ["openrouter:z-ai/free-a:free", "openrouter:openai/paid-y"], "chosen configured paid tier is used for the retry")
        PaidTierStore.clear()

        // MCP store: Context7 preset, token field storage, custom servers, enable/disable.
        defaults.removeObject(forKey: MCPStore.storageKey)
        defaults.removeObject(forKey: MCPStore.useKey)
        let initialServers = MCPStore.load()
        check(initialServers.contains(where: { $0.id == MCPStore.context7ID && $0.builtIn && $0.url == MCPStore.context7URL }), "Context7 built-in MCP server is present by default")
        check(initialServers.first(where: { $0.isContext7 })?.enabled == false, "Context7 is opt-in until enabled or a key is saved")
        check(initialServers.contains(where: { $0.isDeepWiki && $0.builtIn && $0.url == MCPStore.deepWikiURL && $0.name == "DeepWiki" }), "DeepWiki built-in MCP server is present by default")
        check(initialServers.first(where: { $0.isDeepWiki })?.enabled == false, "DeepWiki is opt-in until enabled")
        if let context7Only = initialServers.first(where: { $0.isContext7 }) {
            MCPStore.save([context7Only])
            let migrated = MCPStore.load()
            check(migrated.prefix(2).map(\.id) == [MCPStore.context7ID, MCPStore.deepWikiID] && migrated[1].builtIn && !migrated[1].enabled, "older MCP settings gain the DeepWiki built-in after Context7 without changing its enabled state")
        }
        check(MCPStore.useDuringGeneration, "MCP generation use defaults on")
        let customServer = MCPStore.makeCustomServer(name: "Docs Server", url: "https://docs.example.com/mcp")
        check(customServer != nil, "custom MCP server config accepts name + http(s) URL")
        check(MCPStore.makeCustomServer(name: "Bad", url: "not a url") == nil, "custom MCP server rejects invalid URLs")
        var savedServers = initialServers
        if let idx = savedServers.firstIndex(where: { $0.isContext7 }) {
            savedServers[idx].enabled = true
            _ = MCPStore.saveToken("synthetic-mcp-token", for: savedServers[idx])
            check(MCPStore.token(for: savedServers[idx]) == "synthetic-mcp-token", "MCP token is stored in the protected token file account")
        }
        if let customServer {
            savedServers.append(customServer)
            _ = MCPStore.saveToken("synthetic-custom-token", for: customServer)
        }
        MCPStore.save(savedServers)
        let reloadedServers = MCPStore.load()
        check(reloadedServers.contains(where: { $0.isContext7 && $0.enabled }), "MCP enabled state persists")
        check(reloadedServers.contains(where: { !$0.builtIn && $0.name == "Docs Server" }), "custom MCP server persists")
        check(MCPStore.enabledServers().count == 2, "enabled MCP servers include Context7 and the custom server")
        MCPStore.setUseDuringGeneration(false)
        check(!MCPStore.useDuringGeneration, "MCP use toggle persists")
        MCPStore.setUseDuringGeneration(true)
        check(MCPStore.mentionTokens(in: "Build app @mcp:context7 and /mcp:docs-server") == ["context7", "docs-server"], "MCP mention tokens parse @mcp: and /mcp: ids")
        check(MCPStore.strippingMentions(from: "Build app @mcp:context7 for charts") == "Build app for charts", "MCP mention tokens are stripped from the app idea")
        let mention = MCPStore.mentionedServers(in: "Build app @mcp:docs-server")
        check(mention.servers.map(\.name) == ["Docs Server"] && mention.strippedPrompt == "Build app", "MCP mention matches a server by name slug")
        let deepWikiMention = MCPStore.mentionedServers(in: "Build app @mcp:deepwiki for facebook/react")
        check(deepWikiMention.servers.map(\.id) == [MCPStore.deepWikiID] && deepWikiMention.strippedPrompt == "Build app for facebook/react", "MCP mention selects the built-in DeepWiki server")
        let unknownMention = MCPStore.mentionedServers(in: "Build app @mcp:nope")
        check(unknownMention.servers.isEmpty && unknownMention.unknown == ["nope"], "unknown MCP mentions are reported")
        check(SkillsStore.invocationTokens(in: "Build app @swiftdata-persistence") == ["swiftdata-persistence"], "@skill-id mention is recognized as a skill invocation")
        check(SkillsStore.invocationTokens(in: "Build app @mcp:context7") == [], "@mcp mention is not treated as a skill invocation")

        // MCP Streamable HTTP client + Context7 automatic docs context via mock server.
        var mcpRequests: [(host: String, auth: String)] = []
        var mcpMethods: [String] = []
        MockURLProtocol.handler = { request in
            let url = request.url!
            let bodyData = MockURLProtocol.body(of: request) ?? Data()
            let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
            let method = json["method"] as? String ?? ""
            let id = json["id"] as? Int
            mcpMethods.append(method)
            mcpRequests.append((url.host ?? "", request.value(forHTTPHeaderField: "Authorization") ?? ""))
            func reply(_ object: [String: Any], status: Int = 200, headers: [String: String] = [:]) -> (HTTPURLResponse, Data) {
                var fields = ["Content-Type": "application/json"]
                headers.forEach { fields[$0.key] = $0.value }
                return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: fields)!, try! JSONSerialization.data(withJSONObject: object))
            }
            if url.host == "mcp.deepwiki.com" {
                if method == "initialize" {
                    return reply(["jsonrpc": "2.0", "id": id ?? 1, "result": ["protocolVersion": "2025-03-26", "capabilities": [String: Any](), "serverInfo": ["name": "mock-deepwiki", "version": "4.0"]]])
                }
                if method == "notifications/initialized" {
                    return (HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: [:])!, Data())
                }
                if method == "tools/list" {
                    let tools: [[String: Any]] = [
                        ["name": "ask_wiki_question", "description": "Ask about a GitHub repository", "inputSchema": ["type": "object", "properties": ["repoName": ["type": "string"], "question": ["type": "string"]], "required": ["repoName", "question"]]],
                        ["name": "read_wiki_contents", "description": "Read repository wiki", "inputSchema": ["type": "object", "properties": ["repoName": ["type": "string"]], "required": ["repoName"]]],
                    ]
                    return reply(["jsonrpc": "2.0", "id": id ?? 2, "result": ["tools": tools]])
                }
                if method == "tools/call" {
                    let params = json["params"] as? [String: Any]
                    let args = params?["arguments"] as? [String: Any]
                    let repo = args?["repoName"] as? String ?? "unknown/repo"
                    let toolName = params?["name"] as? String ?? ""
                    let text = toolName == "ask_wiki_question" ? "DeepWiki answer for \(repo): use the Repository and Store patterns from React Native." : "DeepWiki contents for \(repo)."
                    return reply(["jsonrpc": "2.0", "id": id ?? 3, "result": ["content": [["type": "text", "text": text]]]])
                }
                return reply(["jsonrpc": "2.0", "id": id ?? 0, "error": ["code": -32601, "message": "Method not found"]])
            }
            if method == "initialize" {
                return reply(
                    ["jsonrpc": "2.0", "id": id ?? 1, "result": ["protocolVersion": "2025-03-26", "capabilities": [String: Any](), "serverInfo": ["name": "mock-context7", "version": "1.0"]]],
                    headers: ["Mcp-Session-Id": "mock-mcp-session"]
                )
            }
            if method == "notifications/initialized" {
                return (HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: [:])!, Data())
            }
            if method == "tools/list" {
                let tools: [[String: Any]] = [
                    ["name": "resolve-library-id", "description": "Resolve a library name to a Context7 ID", "inputSchema": ["type": "object", "properties": ["query": ["type": "string"], "libraryName": ["type": "string"]], "required": ["query", "libraryName"]]],
                    ["name": "query-docs", "description": "Query documentation", "inputSchema": ["type": "object", "properties": ["libraryId": ["type": "string"], "query": ["type": "string"], "language": ["type": "string"]], "required": ["libraryId", "query"]]],
                ]
                return reply(["jsonrpc": "2.0", "id": id ?? 2, "result": ["tools": tools]])
            }
            if method == "tools/call" {
                let params = json["params"] as? [String: Any]
                let toolName = params?["name"] as? String ?? ""
                let text: String
                if toolName == "resolve-library-id" {
                    text = "Title: SwiftUI\nContext7-compatible library ID: /websites/developer_apple_swiftui\nCode snippets: yes"
                } else {
                    text = "SwiftUI docs snippet: use NavigationStack and @Observable for state."
                }
                return reply(["jsonrpc": "2.0", "id": id ?? 3, "result": ["content": [["type": "text", "text": text]]]])
            }
            return reply(["jsonrpc": "2.0", "id": id ?? 0, "error": ["code": -32601, "message": "Method not found"]])
        }
        if let context7 = MCPStore.load().first(where: { $0.isContext7 }) {
            let testMessage = try await MCPDiagnostics.test(server: context7, token: "synthetic-mcp-token", session: mockSession)
            check(testMessage.contains("Connected — 2 tools") && testMessage.contains("query-docs"), "MCP diagnostics connects, initializes and lists tools")
        }
        let mcpLog = TestLog()
        let mcpContext = await MCPContextProvider.gather(
            prompt: "Build a SwiftUI app with a chart",
            requestName: "MCPDemo",
            onOutput: { line in mcpLog.append(line) },
            session: mockSession
        )
        check(mcpContext.contains("### Context7"), "MCP context includes a Context7 section")
        check(mcpContext.contains("SwiftUI docs snippet: use NavigationStack"), "Context7 query-docs result is injected into agent context")
        MCPStore.setUseDuringGeneration(false)
        let mentionedMCPLog = TestLog()
        let mentionedMCPContext = await MCPContextProvider.gather(
            prompt: "Build a SwiftUI app with a chart @mcp:context7",
            requestName: "MCPDemo",
            onOutput: { line in mentionedMCPLog.append(line) },
            session: mockSession
        )
        check(mentionedMCPContext.contains("### Context7") && mentionedMCPLog.contains("MCP: using mentioned server: Context7"), "MCP mention selects a server even when the MCP use master switch is off")
        MCPStore.setUseDuringGeneration(true)
        check(mcpLog.contains("MCP: Context7 resolved SwiftUI → /websites/developer_apple_swiftui"), "Context7 resolves the framework library")
        check(mcpRequests.contains(where: { $0.host == "mcp.context7.com" && $0.auth == "Bearer synthetic-mcp-token" }), "Context7 requests carry only the Context7 token")
        check(!mcpRequests.contains(where: { $0.host == "mcp.context7.com" && $0.auth.contains("custom") }), "custom server token is never sent to Context7")
        check(mcpRequests.contains(where: { $0.host == "docs.example.com" && $0.auth == "Bearer synthetic-custom-token" }), "custom MCP server requests carry their own token")
        check(mcpMethods.contains("initialize") && mcpMethods.contains("tools/list") && mcpMethods.contains("tools/call"), "MCP handshake, tools/list and tools/call are used")
        // DeepWiki built-in: enabled opt-in, answers questions about a GitHub owner/repo, keyless.
        var withDeepWiki = MCPStore.load()
        if let deepWikiIndex = withDeepWiki.firstIndex(where: { $0.isDeepWiki }) {
            withDeepWiki[deepWikiIndex].enabled = true
        }
        MCPStore.save(withDeepWiki)
        check(MCPStore.load().first(where: { $0.isDeepWiki })?.enabled == true, "DeepWiki enabled state persists")
        let deepWikiLog = TestLog()
        let deepWikiContext = await MCPContextProvider.gather(
            prompt: "Build a SwiftUI app inspired by https://github.com/facebook/react",
            requestName: "DeepWikiDemo",
            onOutput: { line in deepWikiLog.append(line) },
            session: mockSession
        )
        check(deepWikiContext.contains("### DeepWiki") && deepWikiContext.contains("DeepWiki answer for facebook/react"), "DeepWiki ask_wiki_question result is injected into agent context")
        check(deepWikiLog.contains("MCP: DeepWiki asking about facebook/react"), "DeepWiki detects a GitHub repository from a URL in the prompt")
        check(mcpRequests.contains(where: { $0.host == "mcp.deepwiki.com" && $0.auth.isEmpty }) && !mcpRequests.contains(where: { $0.host == "mcp.deepwiki.com" && !$0.auth.isEmpty }), "DeepWiki requests are keyless and carry no token")
        let deepWikiMentionLog = TestLog()
        let deepWikiMentionContext = await MCPContextProvider.gather(
            prompt: "Build a SwiftUI bridge for facebook/react @mcp:deepwiki",
            requestName: "DeepWikiMentionDemo",
            onOutput: { line in deepWikiMentionLog.append(line) },
            session: mockSession
        )
        check(deepWikiMentionContext.contains("### DeepWiki") && deepWikiMentionLog.contains("MCP: DeepWiki asking about facebook/react"), "DeepWiki mention accepts a bare owner/repo in the prompt")
        MCPStore.setUseDuringGeneration(false)
        let deepWikiSkipLog = TestLog()
        let deepWikiSkipContext = await MCPContextProvider.gather(
            prompt: "Build a SwiftUI app @mcp:deepwiki",
            requestName: "DeepWikiSkipDemo",
            onOutput: { line in deepWikiSkipLog.append(line) },
            session: mockSession
        )
        check(deepWikiSkipContext.isEmpty && deepWikiSkipLog.contains("DeepWiki needs a GitHub repository"), "DeepWiki skips safely when the prompt has no GitHub repository")
        MCPStore.setUseDuringGeneration(true)
        let sseData = "event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"ok\":true}}\n\n".data(using: .utf8)!
        check(MCPHTTPClient.parseBody(sseData, expectedID: 7)?["result"] != nil, "MCP client parses SSE data replies")
        let jsonReplyData = "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"ok\":true}}".data(using: .utf8)!
        let mismatchReplyData = "{\"jsonrpc\":\"2.0\",\"id\":9,\"result\":{\"ok\":true}}".data(using: .utf8)!
        check(MCPHTTPClient.parseBody(jsonReplyData, expectedID: 7)?["result"] != nil, "MCP client parses JSON replies matching the request id")
        check(MCPHTTPClient.parseBody(mismatchReplyData, expectedID: 7) == nil, "MCP client rejects JSON replies with a different request id")
        check(MCPHTTPClient.parseBody(sseData, expectedID: 9) == nil, "MCP client rejects SSE replies with a different request id")
        MockURLProtocol.handler = { request in
            let url = request.url!
            if url.path == "/mcp" {
                return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: ["Location": "/session/abc/mcp"])!, Data())
            }
            let bodyData = MockURLProtocol.body(of: request) ?? Data()
            let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any] ?? [:]
            let method = json["method"] as? String ?? ""
            let id = json["id"] as? Int ?? 1
            if method == "notifications/initialized" {
                return (HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: [:])!, Data())
            }
            var result: [String: Any] = ["protocolVersion": "2025-03-26", "capabilities": [String: Any](), "serverInfo": ["name": "redirect-mock", "version": "1.0"]]
            if method == "tools/list" {
                result = ["tools": [["name": "search_docs", "description": "docs", "inputSchema": ["type": "object", "properties": ["query": ["type": "string"]]]]]]
            }
            let object: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, try! JSONSerialization.data(withJSONObject: object))
        }
        do {
            let redirectServer = MCPServerConfig(id: "custom-redirect", name: "Redirect", url: "https://docs.example.com/mcp", enabled: true, builtIn: false)
            let redirectClient = try MCPHTTPClient(server: redirectServer, token: nil, session: mockSession)
            let redirectTools = try await redirectClient.connect()
            check(redirectTools.count == 1 && redirectTools.first?.name == "search_docs", "MCP client follows a 404 session endpoint redirect and retries the request")
        } catch {
            check(false, "MCP 404 session redirect failed: \(error)")
        }

        // App icon generator: free prompt, iOS 26 normalization, opaque 1024 PNG and asset catalog JSON.
        let iconPrompt = AppIconGenerator.iconPrompt(for: "a bold orange rocket", appName: "RocketDemo")
        check(iconPrompt.contains("iOS 26") && iconPrompt.contains("no text") && iconPrompt.contains("no rounded corners") && iconPrompt.contains("no watermark"), "free icon prompt follows iOS 26 icon rules")
        let iconJSON = AppIconGenerator.appIconSetContentsJSON()
        check(iconJSON.contains("AppIcon-1024.png") && iconJSON.contains("\"platform\" : \"ios\"") && iconJSON.contains("1024x1024"), "AppIcon.appiconset Contents.json is iOS 1024 format")
        if let transparentInput = makeTestPNG(width: 64, height: 64, transparent: true) {
            do {
                let normalized = try AppIconGenerator.normalizeIcon(transparentInput)
                let dims = AppIconGenerator.pixelDimensions(ofPNG: normalized)
                check(dims?.width == 1024 && dims?.height == 1024, "icon normalization produces a 1024×1024 PNG")
                check(dims?.hasAlpha == false, "icon normalization strips transparency/alpha")
                if let corner = pixelRGB(normalized, x: 990, y: 990) {
                    check(!(corner.r > 220 && corner.g < 60 && corner.b > 220), "icon normalization removes the free-service corner wordmark")
                } else {
                    check(false, "could not sample the normalized icon corner")
                }
            } catch {
                check(false, "icon normalization failed: \(error)")
            }
        } else {
            check(false, "could not build test PNG")
        }
        if let rawSmallPNG = makeTestPNG(width: 64, height: 64, transparent: false) {
            check(!AppIconGenerator.isUsableIconPNG(rawSmallPNG), "icon validation rejects non-1024 or transparent artwork")
        }
        let iconRecorder = MockRecorder()
        MockURLProtocol.handler = { request in
            iconRecorder.chatRequests.append(request.url?.absoluteString ?? "")
            guard let png = QuotaTests.makeTestPNG(width: 64, height: 64, transparent: false) else {
                return (HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!, Data())
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!, png)
        }
        do {
            let generated = try await AppIconGenerator.generate(description: "a bold orange rocket", appName: "RocketDemo", session: mockSession)
            let dims = AppIconGenerator.pixelDimensions(ofPNG: generated.pngData)
            check(dims?.width == 1024 && dims?.height == 1024 && dims?.hasAlpha == false, "free icon generator returns a normalized opaque 1024 PNG")
            check(generated.provider == AppIconGenerator.pollinationsProviderName, "icon generation uses Pollinations first")
            check(AppIconGenerator.isUsableIconPNG(generated.pngData), "normalized icon passes AppIcon validation")
            check(iconRecorder.chatRequests.first?.contains("image.pollinations.ai/prompt/") == true, "free icon generator calls Pollinations image endpoint")
            check(iconRecorder.chatRequests.first?.contains("width=1024&height=1024") == true, "free icon request asks for a square 1024 image")
            let decodedURL = iconRecorder.chatRequests.first?.removingPercentEncoding ?? ""
            check(decodedURL.contains("bold orange rocket") && decodedURL.contains("no text"), "free icon request carries the description and icon rules")
            _ = try await AppIconGenerator.generate(description: "a bold orange rocket", appName: "RocketDemo", seedOverride: 12345, session: mockSession)
            check(iconRecorder.chatRequests.last?.contains("seed=12345") == true, "icon preview variations use a different seed")
        } catch {
            check(false, "free icon generator failed: \(error)")
        }

        // Free icon fallback: Pollinations rate-limited → anonymous AI Horde (no user tokens).
        let fallbackRecorder = MockRecorder()
        MockURLProtocol.handler = { request in
            let url = request.url!
            let host = url.host ?? ""
            if host.contains("pollinations") {
                fallbackRecorder.chatRequests.append("pollinations")
                return (HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Content-Type": "text/plain"])!, Data("rate limited".utf8))
            }
            if host == "aihorde.net" && url.path.hasSuffix("/generate/async") {
                fallbackRecorder.chatRequests.append("horde-submit")
                fallbackRecorder.chatBodies.append("apikey=" + (request.value(forHTTPHeaderField: "apikey") ?? ""))
                if let body = MockURLProtocol.body(of: request) {
                    fallbackRecorder.chatBodies.append(String(decoding: body, as: UTF8.self))
                }
                return (HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data("{\"id\":\"mock-job-1\"}".utf8))
            }
            if host == "aihorde.net" && url.path.contains("/generate/check/mock-job-1") {
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data("{\"done\":true}".utf8))
            }
            if host == "aihorde.net" && url.path.contains("/generate/status/mock-job-1") {
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, Data("{\"generations\":[{\"img\":\"https://images.aihorde.net/mock-icon.png\"}]}".utf8))
            }
            if host == "images.aihorde.net" {
                let png = QuotaTests.makeTestPNG(width: 64, height: 64, transparent: false)!
                return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!, png)
            }
            return (HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }
        do {
            let fallbackIcon = try await AppIconGenerator.generate(description: "a bold orange rocket", appName: "RocketDemo", session: mockSession)
            check(fallbackIcon.provider == AppIconGenerator.aiHordeProviderName && AppIconGenerator.isUsableIconPNG(fallbackIcon.pngData), "icon generator falls back to AI Horde when Pollinations is rate-limited")
            check(fallbackRecorder.chatRequests.contains("pollinations") && fallbackRecorder.chatRequests.contains("horde-submit"), "Pollinations is tried first, then the AI Horde fallback")
            let fallbackBodies = fallbackRecorder.chatBodies.joined(separator: "\n")
            check(fallbackBodies.contains("apikey=0000000000") && fallbackBodies.contains("\"width\":1024") && fallbackBodies.contains("\"height\":1024"), "AI Horde fallback uses the anonymous key, a 1024 square and no configured provider token")
        } catch {
            check(false, "free icon fallback failed: \(error)")
        }

        // Agent Skills: SKILL.md parsing, built-in starter skills, storage, invocation and CodingAgent injection.
        let skillsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ios-builder-skills-\(UUID().uuidString)", isDirectory: true)
        let skillDefaultsName = "ios-builder-skills-tests-\(UUID().uuidString)"
        let skillDefaults = UserDefaults(suiteName: skillDefaultsName) ?? .standard
        defer {
            try? FileManager.default.removeItem(at: skillsRoot)
            skillDefaults.removePersistentDomain(forName: skillDefaultsName)
            FreeModelRouterStore.setEnabled(true)
        }
        let skillStore = SkillsStore(directory: skillsRoot)
        let seededSkills = skillStore.load(defaults: skillDefaults)
        check(seededSkills.count == 3, "three built-in starter skills are seeded")
        check(seededSkills.contains(where: { $0.id == "iphone-duo-adaptive-layout" && $0.enabled && $0.builtIn }), "built-in iPhone Duo adaptive-layout skill is enabled")
        check(seededSkills.contains(where: { $0.id == "accessibility-voiceover" && $0.enabled }), "built-in Accessibility & VoiceOver skill is enabled")
        check(seededSkills.contains(where: { $0.id == "swiftdata-persistence" && !$0.enabled }), "built-in SwiftData skill is seeded disabled (opt-in)")
        let skillMarkdown = """
        ---
        name: "Chart Styling"
        description: 'Use Swift Charts with accessible styling'
        enabled: true
        builtIn: false
        ---
        Always add accessibilityLabel to charts.
        """
        do {
            let parsedSkill = try SkillsStore.parseSkillMarkdown(skillMarkdown, id: "chart-styling")
            check(parsedSkill.name == "Chart Styling", "SKILL.md YAML frontmatter name parses quoted values")
            check(parsedSkill.description == "Use Swift Charts with accessible styling", "SKILL.md YAML frontmatter description parses single-quoted values")
            check(parsedSkill.enabled && !parsedSkill.builtIn, "SKILL.md frontmatter booleans parse")
            check(parsedSkill.instructions == "Always add accessibilityLabel to charts.", "SKILL.md Markdown body becomes the skill instructions")
            let savedSkill = try skillStore.save(parsedSkill)
            let skillFile = skillStore.fileURL(for: savedSkill.id)
            check(FileManager.default.fileExists(atPath: skillFile.path) && skillFile.lastPathComponent == "SKILL.md", "skills are stored as Skills/<id>/SKILL.md")
            let rawSkillFile = try String(contentsOf: skillFile, encoding: .utf8)
            check(rawSkillFile.contains("name: Chart Styling") && rawSkillFile.contains("enabled: true") && rawSkillFile.contains("Always add accessibilityLabel"), "saved SKILL.md serializes frontmatter and body")
            let loadedSkills = skillStore.allSkills()
            check(loadedSkills.contains(where: { $0.id == "chart-styling" }), "saved skill reloads from disk")
            let activeFromPrompt = skillStore.activeSkills(forPrompt: "Build a health dashboard /chart-styling", from: loadedSkills)
            check(activeFromPrompt.contains(where: { $0.id == "chart-styling" }) && activeFromPrompt.contains(where: { $0.id == "accessibility-voiceover" }), "enabled skills and /skill invocation are active")
            check(!activeFromPrompt.contains(where: { $0.id == "swiftdata-persistence" }), "a disabled skill is not active by default")
            let disabledInvoked = skillStore.activeSkills(forPrompt: "Track my habits /swiftdata-persistence", from: loadedSkills)
            check(disabledInvoked.contains(where: { $0.id == "swiftdata-persistence" }), "slash invocation applies a disabled skill for that generation")
            let strippedPrompt = skillStore.promptByStrippingInvocations(from: "Build a health dashboard /chart-styling", skills: loadedSkills)
            check(strippedPrompt == "Build a health dashboard", "slash skill invocation is stripped from the app idea")
            try skillStore.setEnabled(false, id: "chart-styling")
            check(skillStore.skill(id: "chart-styling")?.enabled == false, "toggling a skill persists to SKILL.md")
            try skillStore.delete(id: "chart-styling")
            check(skillStore.skill(id: "chart-styling") == nil, "deleting a skill removes its folder")
            let importURL = FileManager.default.temporaryDirectory.appendingPathComponent("skill-import-\(UUID().uuidString).md")
            try skillMarkdown.write(to: importURL, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: importURL) }
            let importedSkill = try skillStore.importSkill(from: importURL)
            let duplicateImportedSkill = try skillStore.importSkill(from: importURL)
            check(importedSkill.id == "chart-styling" && !importedSkill.builtIn && importedSkill.enabled, "importing a SKILL.md creates an enabled custom skill")
            check(duplicateImportedSkill.id == "chart-styling-2", "importing a duplicate skill gets a unique id")
        } catch {
            check(false, "SkillsStore test failed: \(error)")
        }

        // Agent memory: user notes and recent successful app summaries are injected into later prompts.
        let memoryRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ios-builder-memory-\(UUID().uuidString)/agent-memory.json")
        defer { try? FileManager.default.removeItem(at: memoryRoot.deletingLastPathComponent()) }
        let memoryStore = AgentMemoryStore(fileURL: memoryRoot)
        check(memoryStore.load().isEmpty, "agent memory starts empty")
        let mockFilesForMemory = [AgentFile(path: "App/ContentView.swift", contents: "import SwiftUI"), AgentFile(path: "Models/Item.swift", contents: "struct Item {}"), AgentFile(path: "Views/ItemView.swift", contents: "import SwiftUI"), AgentFile(path: "Store/ItemStore.swift", contents: "import Observation")]
        let addedMemory = memoryStore.add(appName: "MemoryDemo", prompt: "A tiny memory demo\nwith multiline prompt", files: mockFilesForMemory, provider: "OpenRouter", model: "free-model")
        check(addedMemory != nil && memoryStore.load().count == 1, "agent memory records a successful run")
        check(memoryStore.load().first?.promptSummary == "A tiny memory demo with multiline prompt", "agent memory stores a compact one-line prompt summary")
        _ = memoryStore.add(appName: "MemoryDemo", prompt: "Updated prompt", files: mockFilesForMemory, provider: "OpenRouter", model: "free-model")
        check(memoryStore.load().count == 1 && memoryStore.load().first?.promptSummary == "Updated prompt", "agent memory replaces an earlier entry for the same app")
        for index in 0..<(AgentMemoryStore.maxEntries + 4) {
            _ = memoryStore.add(appName: "App\(index)", prompt: "Prompt \(index)", files: mockFilesForMemory, provider: "OpenRouter", model: "free-model")
        }
        check(memoryStore.load().count == AgentMemoryStore.maxEntries, "agent memory is capped to the newest entries")
        let memorySection = AgentMemoryStore.promptSection(notes: "Prefer compact cards with system materials.", entries: memoryStore.load())
        check(memorySection.contains("User preferences and project notes") && memorySection.contains("Prefer compact cards") && memorySection.contains("Recent successful apps built in this app") && memorySection.contains("App/ContentView.swift"), "agent memory prompt section includes notes and recent app summaries")
        memoryStore.clear()
        check(memoryStore.load().isEmpty, "agent memory can be cleared")

        let syntaxGood = await CodingAgent.swiftSyntaxIssue(for: [AgentFile(path: "App/ContentView.swift", contents: "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Hi\") } }")])
        let syntaxBad = await CodingAgent.swiftSyntaxIssue(for: [AgentFile(path: "App/ContentView.swift", contents: "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Hi\") }")])
        check(syntaxGood == nil, "swift syntax checker accepts valid Swift")
        check(syntaxBad?.contains("error:") == true, "swift syntax checker reports broken Swift for repair")

        let injectionRecorder = MockRecorder()
        MockURLProtocol.handler = { request in
            injectionRecorder.chatRequests.append(request.url?.absoluteString ?? "")
            if let body = MockURLProtocol.body(of: request) {
                injectionRecorder.chatBodies.append(String(decoding: body, as: UTF8.self))
            }
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (response, successOpenAI.data(using: .utf8)!)
        }
        FreeModelRouterStore.setEnabled(false)
        let skillSettings = AISettings(provider: .custom, baseURL: "http://127.0.0.1:9/v1", model: "mock")
        let injectedSkill = AgentSkill(id: "chart-styling", name: "Chart Styling", description: "Use Swift Charts with accessible styling", instructions: "Always add accessibilityLabel to charts.", enabled: true, builtIn: false)
        let skillLog = TestLog()
        do {
            let skillFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "SkillDemo"),
                prompt: "Build a health dashboard /chart-styling",
                settings: skillSettings,
                token: "",
                skills: [injectedSkill],
                session: mockSession,
                memoryNotes: "Prefer compact cards with system materials.",
                projectMemory: [AgentMemoryEntry(id: "m1", createdAt: Date(), appName: "EarlierApp", promptSummary: "A budget tracker", files: ["App/ContentView.swift", "Models/Budget.swift"], provider: "OpenRouter", model: "free-model")],
                onOutput: { line in skillLog.append(line) }
            )
            check(skillFiles.count == 4, "CodingAgent succeeds with an injected skill")
            let requestBody = injectionRecorder.chatBodies.first(where: { $0.contains("\"messages\"") }) ?? ""
            check(requestBody.contains("Agent Skills") && requestBody.contains("Always add accessibilityLabel to charts."), "CodingAgent injects enabled skill instructions into the system prompt")
            check(requestBody.contains("Workflow (plan, then build)") && requestBody.contains("<plan>"), "CodingAgent system prompt asks for a plan block before the files")
            check(requestBody.contains("User preferences and project notes") && requestBody.contains("Prefer compact cards with system materials.") && requestBody.contains("EarlierApp: A budget tracker"), "CodingAgent injects agent memory notes and recent app summaries into the system prompt")
            check(requestBody.contains("App idea:\\nBuild a health dashboard") && !requestBody.contains("Build a health dashboard /chart-styling"), "slash skill invocation is stripped from the user prompt")
            check(requestBody.contains("iPhone Duo") && requestBody.contains("Adaptive layout for every iPhone"), "CodingAgent system prompt includes iPhone Duo adaptive-layout rules")
            check(skillLog.lines.contains(where: { $0.contains("Skills: Chart Styling (/chart-styling)") }), "active skills are logged in Agent output")
        } catch {
            check(false, "skill injection test failed: \(error)")
        }

        // Project drafts: save/load .iosproject model (fields + embedded icon preview).
        let draft = ProjectDraft(
            name: "Game2048",
            organization: "com.example",
            minimum: "18.0",
            version: "1.2.3",
            devices: .universal,
            destinationPath: "/Users/example/Developer",
            prompt: "A sleek 2048 puzzle game with a 4x4 grid",
            iconDescription: "A glossy blue 2x2 grid icon",
            generateIcon: true,
            iconPreviewPNG: Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03]),
            iconPreviewAppName: "Game2048",
            iconPreviewDescription: "A glossy blue 2x2 grid icon",
            iconPreviewVariation: 2,
            iconChoice: .accepted,
            usedSkills: [ProjectDraft.SkillSnapshot(id: "iphone-duo-adaptive-layout", name: "iPhone Duo & Adaptive Layout", description: "Adaptive layouts", instructions: "Use adaptive SwiftUI layout.", enabled: true, builtIn: true)],
            usedMCPServers: [ProjectDraft.MCPServerSnapshot(id: "context7", name: "Context7", url: "https://mcp.context7.com/mcp", enabled: true, builtIn: true)],
            useMCPServers: true,
            aiProvider: "OpenRouter",
            aiBaseURL: "https://openrouter.ai/api/v1",
            aiModel: "z-ai/glm-5.3:free"
        )
        do {
            let encodedDraft = try draft.encoded()
            let decodedDraft = try ProjectDraft.decode(encodedDraft)
            check(decodedDraft == draft, "project draft .iosproject round-trips all fields and icon preview")
            let draftURL = FileManager.default.temporaryDirectory.appendingPathComponent("draft-\(UUID().uuidString).iosproject")
            defer { try? FileManager.default.removeItem(at: draftURL) }
            try encodedDraft.write(to: draftURL, options: .atomic)
            let loadedDraft = try ProjectDraft.decode(contentsOf: draftURL)
            check(loadedDraft.name == "Game2048" && loadedDraft.version == "1.2.3" && loadedDraft.devices == .universal && loadedDraft.iconChoice == .accepted && loadedDraft.iconPreviewPNG == draft.iconPreviewPNG, "saved .iosproject file reloads from disk")
            let encodedText = String(decoding: encodedDraft, as: UTF8.self)
            check(encodedText.contains("\"schemaVersion\" : 1") && encodedText.contains("\"iconChoice\" : \"accepted\"") && encodedText.contains("\"devices\" : \"iPhone + iPad\""), "project draft JSON is readable and versioned")
            check(decodedDraft.usedSkills?.first?.id == "iphone-duo-adaptive-layout" && decodedDraft.usedMCPServers?.first?.id == "context7" && decodedDraft.useMCPServers == true && decodedDraft.aiProvider == "OpenRouter" && decodedDraft.aiModel == "z-ai/glm-5.3:free", "project draft saves used skills, MCP servers and AI provider/model selection")
            var adaptedDraft = decodedDraft
            adaptedDraft.adaptations = [ProjectDraft.AdaptationSnapshot(prompt: "Add a Leaderboard", date: "2026-12-19T06:50:00Z", files: ["Views/LeaderboardView.swift"], iconChanged: false, iconDescription: nil, provider: "OpenRouter", model: "z-ai/glm-5.3:free", summary: "1 source file")]
            let adaptedData = try adaptedDraft.encoded()
            let decodedAdapted = try ProjectDraft.decode(adaptedData)
            check(decodedAdapted.prompt == decodedDraft.prompt && decodedAdapted.adaptations?.first?.prompt == "Add a Leaderboard" && decodedAdapted.adaptations?.first?.files == ["Views/LeaderboardView.swift"], "project draft keeps the original prompt and adaptation prompts when overwritten")
            check(decodedAdapted.aiProvider == "OpenRouter" && decodedAdapted.usedMCPServers?.first?.id == "context7", "overwritten project draft keeps new settings alongside adaptation history")
            check(!encodedText.contains("api-key") && !encodedText.contains("sk-or-") && !encodedText.lowercased().contains("token"), "project draft does not store AI tokens or MCP tokens")
            let minimalDraft = ProjectDraft(name: "", organization: "com.example", minimum: "18.0", devices: .phone, destinationPath: "/tmp")
            let minimalData = try minimalDraft.encoded()
            let minimalDecoded = try ProjectDraft.decode(minimalData)
            check(minimalDecoded == minimalDraft && minimalDecoded.iconPreviewPNG == nil && minimalDecoded.developerName == nil && minimalDecoded.developerLogoPNG == nil, "minimal project draft round-trips without icon preview or developer identity")
            check(ProjectDraft.fileName(for: "Game2048") == "Game2048.iosproject", "draft file name uses the app name and .iosproject extension")
            check(ProjectDraft.baseName(for: "Game2048") == "Game2048" && ProjectDraft.fileName(for: "") == "MyApp.iosproject" && ProjectDraft.fileName(for: "My App/1") == "My-App-1.iosproject", "draft file names are sanitized")
            let futureDraft = encodedText.replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 99")
            do {
                _ = try ProjectDraft.decode(Data(futureDraft.utf8))
                check(false, "project draft from a newer schema should be rejected")
            } catch {
                check(error.localizedDescription.contains("newer version"), "project draft from a newer version is rejected with a clear message")
            }
            let badDevices = encodedText.replacingOccurrences(of: "iPhone + iPad", with: "Watch")
            do {
                _ = try ProjectDraft.decode(Data(badDevices.utf8))
                check(false, "project draft with an invalid devices value should be rejected")
            } catch {
                check(error.localizedDescription.contains("devices"), "invalid project draft devices value is reported")
            }
            let badChoice = encodedText.replacingOccurrences(of: "\"iconChoice\" : \"accepted\"", with: "\"iconChoice\" : \"maybe\"")
            do {
                _ = try ProjectDraft.decode(Data(badChoice.utf8))
                check(false, "project draft with an invalid icon choice should be rejected")
            } catch {
                check(error.localizedDescription.contains("iconChoice"), "invalid project draft icon choice value is reported")
            }
            do {
                _ = try ProjectDraft.decode(Data("{not valid json".utf8))
                check(false, "malformed project file should be rejected")
            } catch {
                check(error.localizedDescription.contains("could not be read"), "malformed project file is rejected with a clear message")
            }
        } catch {
            check(false, "project draft test failed: \(error)")
        }

        // Developer identity: name in UserDefaults, logo PNG in Application Support, both in drafts.
        let developerRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ios-builder-developer-\(UUID().uuidString)", isDirectory: true)
        let developerSuite = "ios-builder-developer-defaults-\(UUID().uuidString)"
        let developerDefaults = UserDefaults(suiteName: developerSuite)!
        defer {
            developerDefaults.removePersistentDomain(forName: developerSuite)
            try? FileManager.default.removeItem(at: developerRoot)
        }
        let developerStore = DeveloperIdentityStore(rootDirectory: developerRoot, defaults: developerDefaults)
        check(developerStore.loadName().isEmpty && developerStore.loadLogoPNG() == nil, "developer identity starts empty")
        developerStore.saveName("JPHsystems Studio")
        check(developerStore.loadName() == "JPHsystems Studio", "developer name persists in preferences")
        if let logoSource = QuotaTests.makeTestPNG(width: 1400, height: 700, transparent: true) {
            do {
                let savedLogo = try developerStore.setLogo(data: logoSource)
                check(savedLogo.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]), "developer logo is normalized to PNG")
                check(developerStore.logoFileURL.path.hasPrefix(developerRoot.path) && developerStore.logoFileURL.lastPathComponent == "DeveloperLogo.png" && developerStore.developerDirectory.lastPathComponent == "Developer", "developer logo is stored in Application Support/Developer")
                check(developerStore.loadLogoPNG() == savedLogo, "developer logo is readable from Application Support")
                let reopenedStore = DeveloperIdentityStore(rootDirectory: developerRoot, defaults: developerDefaults)
                check(reopenedStore.loadIdentity() == DeveloperIdentity(name: "JPHsystems Studio", logoPNG: savedLogo), "developer name and logo persist across store instances")
                let ignoredEmptyDraft = developerStore.restoreFromDraft(name: "", logoPNG: Data())
                check(!ignoredEmptyDraft && developerStore.loadIdentity() == DeveloperIdentity(name: "JPHsystems Studio", logoPNG: savedLogo), "restoring a draft with empty developer fields never erases the saved identity")
                let ignoredWhitespaceDraft = developerStore.restoreFromDraft(name: "   ", logoPNG: nil)
                check(!ignoredWhitespaceDraft && developerStore.loadIdentity() == DeveloperIdentity(name: "JPHsystems Studio", logoPNG: savedLogo), "restoring a draft with missing developer logo preserves the saved logo")
                let domain = developerDefaults.persistentDomain(forName: developerSuite) ?? [:]
                check(!domain.values.contains(where: { ($0 as? Data) == savedLogo }) && developerDefaults.data(forKey: "developerLogoPNG") == nil, "developer logo image is not stored in UserDefaults")
                if let source = CGImageSourceCreateWithData(savedLogo as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    check(image.width == 1024 && image.height == 512, "developer logo is scaled to at most 1024 px on its longest side")
                } else {
                    check(false, "normalized developer logo could not be decoded")
                }
                let devDraft = ProjectDraft(name: "DevApp", organization: "com.example", minimum: "18.0", devices: .phone, destinationPath: "/tmp", developerName: "JPHsystems Studio", developerLogoPNG: savedLogo)
                let devDecoded = try ProjectDraft.decode(devDraft.encoded())
                check(devDecoded.developerName == "JPHsystems Studio" && devDecoded.developerLogoPNG == savedLogo, "project draft includes developer name and logo snapshot")
                developerStore.removeLogo()
                check(developerStore.loadLogoPNG() == nil && !FileManager.default.fileExists(atPath: developerStore.logoFileURL.path), "removing developer logo deletes the stored image")
            } catch {
                check(false, "developer identity test failed: \(error)")
            }
        } else {
            check(false, "could not build a test image for the developer logo test")
        }
        do {
            try developerStore.setLogo(data: Data("not an image".utf8))
            check(false, "invalid developer logo should be rejected")
        } catch {
            check(error.localizedDescription.contains("not a valid PNG or JPG"), "invalid developer logo is rejected with a clear message")
        }
        do {
            try developerStore.setLogo(data: Data(repeating: 0x41, count: DeveloperIdentityStore.maxInputBytes + 1))
            check(false, "oversized developer logo should be rejected")
        } catch {
            check(error.localizedDescription.contains("too large"), "oversized developer logo is rejected with a clear message")
        }

        // Saved app icon library: Use icon stores the PNG + metadata for later reuse without regenerating.
        let savedIconsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ios-builder-saved-icons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: savedIconsRoot) }
        let savedIconStore = SavedIconStore(directory: savedIconsRoot)
        check(savedIconStore.load().isEmpty, "saved icon library starts empty")
        if let usablePNG = makeTestPNG(width: 1024, height: 1024, transparent: false) {
            do {
                let firstSaved = try savedIconStore.save(pngData: usablePNG, appName: "Game2048", description: "A glossy blue 2x2 grid icon", variation: 2)
                let secondSaved = try savedIconStore.save(pngData: usablePNG, appName: "HelloWorld", description: "A joyful sky-blue sun", variation: 0)
                let loadedIcons = savedIconStore.load()
                check(loadedIcons.count == 2 && loadedIcons.contains(where: { $0.id == firstSaved.id && $0.appName == "Game2048" && $0.description == "A glossy blue 2x2 grid icon" && $0.variation == 2 }), "accepted icons are saved with app name, description and variation")
                check(savedIconStore.iconData(for: firstSaved.id) == usablePNG, "saved icon PNG is stored and readable for later use")
                check(SavedIconStore(directory: savedIconsRoot).load().contains(where: { $0.id == secondSaved.id }), "saved icons persist across store instances")
                check(SavedIconStore.isSafeID(firstSaved.id) && !SavedIconStore.isSafeID("../escape"), "saved icon ids are path-safe")
                try savedIconStore.delete(id: firstSaved.id)
                check(savedIconStore.load().map { $0.id } == [secondSaved.id], "deleting a saved icon removes only that icon")
                check(savedIconStore.iconData(for: firstSaved.id) == nil, "deleted saved icon data is gone")
                do {
                    try savedIconStore.save(pngData: Data([0x01, 0x02, 0x03]), appName: "Broken", description: "Not a PNG", variation: 0)
                    check(false, "saved icon library should reject unusable PNG data")
                } catch {
                    check(error.localizedDescription.contains("1024×1024"), "saved icon library rejects unusable PNGs with a clear message")
                }
            } catch {
                check(false, "saved icon library test failed: \(error)")
            }
        } else {
            check(false, "could not build a usable 1024 PNG for the saved icon test")
        }

        // Update checker: public GitHub latest-release endpoint, version comparison and DMG link.
        check(UpdateChecker.isVersion("0.17.0", newerThan: "0.16.2"), "update check treats a newer marketing version as an update")
        check(!UpdateChecker.isVersion("0.16.2", newerThan: "0.16.2") && !UpdateChecker.isVersion("0.16.1", newerThan: "0.16.2"), "update check does not flag the current or an older version")
        check(UpdateChecker.isVersion("1.0", newerThan: "0.9.9") && UpdateChecker.isVersion("0.16.10", newerThan: "0.16.9"), "update check compares numeric version components")
        UserDefaults.standard.set("0.17.0", forKey: UpdateChecker.simulateVersionKey)
        check(UpdateChecker.effectiveCurrentVersion == "0.17.0" && UpdateChecker.isVersion("0.18.0", newerThan: UpdateChecker.effectiveCurrentVersion), "update check supports a simulated older version for testing the update flow")
        UserDefaults.standard.removeObject(forKey: UpdateChecker.simulateVersionKey)
        let releaseJSON: [String: Any] = [
            "tag_name": "v0.17.0",
            "html_url": "https://github.com/jphermans/ios-build-assistant/releases/tag/v0.17.0",
            "body": "Release notes",
            "published_at": "2026-12-19T06:30:00Z",
            "assets": [["name": "iOS-Build-Assistant-0.17.0.dmg", "browser_download_url": "https://github.com/jphermans/ios-build-assistant/releases/download/v0.17.0/iOS-Build-Assistant-0.17.0.dmg"]],
        ]
        do {
            let parsed = try UpdateChecker.parseRelease(data: try JSONSerialization.data(withJSONObject: releaseJSON))
            check(parsed.version == "0.17.0" && parsed.tag == "v0.17.0" && parsed.downloadURL?.lastPathComponent == "iOS-Build-Assistant-0.17.0.dmg", "update check parses the latest release tag and DMG asset URL")
            check(parsed.releaseURL.absoluteString.hasSuffix("/v0.17.0"), "update check keeps the GitHub release page URL")
        } catch {
            check(false, "update check release parsing failed: \(error)")
        }
        MockURLProtocol.handler = { request in
            let url = request.url!
            let data = try! JSONSerialization.data(withJSONObject: releaseJSON)
            return (HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, data)
        }
        do {
            let latest = try await UpdateChecker.latestRelease(session: mockSession)
            check(latest.version == "0.17.0" && latest.downloadURL != nil, "update check fetches and parses the latest GitHub release")
        } catch {
            check(false, "update check fetch failed: \(error)")
        }

        // Adapt mode validation: incremental Swift files are accepted, unsafe paths or a second entry point are rejected.
        let adaptFiles = [AgentFile(path: "Views/LeaderboardView.swift", contents: "import SwiftUI\nstruct LeaderboardView: View { var body: some View { Text(\"Scores\") } }")]
        do {
            let validated = try CodingAgent.validateAdaptFiles(adaptFiles, appName: "Game2048")
            check(validated.count == 1 && validated[0].path == "Views/LeaderboardView.swift", "adapt mode accepts a single new Swift file")
            let reparsed = try CodingAgent.parseAdaptFiles("===FILE: Views/LeaderboardView.swift===\nimport SwiftUI\nstruct LeaderboardView: View { var body: some View { Text(\"Scores\") } }\n===END FILE===", appName: "Game2048")
            check(reparsed.count == 1, "adapt mode parses incremental file blocks")
            var rejected = false
            do {
                _ = try CodingAgent.validateAdaptFiles([AgentFile(path: "App/Game2048App.swift", contents: "import SwiftUI\n@main struct Game2048App: App { var body: some Scene { WindowGroup { Text(\"x\") } } }")], appName: "Game2048")
            } catch { rejected = true }
            check(rejected, "adapt mode refuses to replace the app entry point")
            rejected = false
            do {
                _ = try CodingAgent.validateAdaptFiles([AgentFile(path: "../Escape.swift", contents: "import SwiftUI\nstruct EscapeView: View { var body: some View { Text(\"x\") } }")], appName: "Game2048")
            } catch { rejected = true }
            check(rejected, "adapt mode rejects unsafe file paths")
        } catch {
            check(false, "adapt validation failed: \(error)")
        }

        // Fast Helper Model: persistence, classification, <plan>/swiftc -parse/small-edit/single-file repair routing and 429 fallback.
        do {
            let helperSettings = AISettings(provider: .openRouter, baseURL: AIProviderKind.openRouter.defaultBaseURL, model: "primary/heavy-model", helperProvider: .groq, helperModelID: "llama-3.3-70b-versatile")
            check(helperSettings.usesHelperForSmallEdits, "helper small-edit routing defaults to true when a helper model is configured")
            let encodedHelper = try JSONEncoder().encode(helperSettings)
            let decodedHelper = try JSONDecoder().decode(AISettings.self, from: encodedHelper)
            check(decodedHelper.helperProvider == .groq && decodedHelper.helperModelID == "llama-3.3-70b-versatile" && decodedHelper.helperModel?.provider == .groq && decodedHelper.helperModel?.model == "llama-3.3-70b-volatile".replacingOccurrences(of: "volatile", with: "versatile"), "AISettings persists the optional helper provider and helper model ID")
            var disabledSmallEdits = helperSettings
            disabledSmallEdits.routeSmallEditsToHelper = false
            let decodedDisabled = try JSONDecoder().decode(AISettings.self, from: try JSONEncoder().encode(disabledSmallEdits))
            check(decodedDisabled.routeSmallEditsToHelper == false && !decodedDisabled.usesHelperForSmallEdits, "AISettings persists routeSmallEditsToHelper = false")
            let legacyData = Data(#"{"provider":"OpenAI","baseURL":"https://api.openai.com/v1","model":"gpt-4o-mini"}"#.utf8)
            let legacyDecoded = try JSONDecoder().decode(AISettings.self, from: legacyData)
            check(legacyDecoded.helperProvider == nil && legacyDecoded.helperModelID == nil && !legacyDecoded.helperConfigured && legacyDecoded.usesHelperForSmallEdits, "older AISettings JSON without helper fields decodes with helper off")
            var aboutDraft = ProjectDraft(name: "AboutApp", organization: "com.example", minimum: "18.0", devices: .phone, destinationPath: "/tmp", useDeveloperIdentityInAbout: true)
            let aboutDecoded = try ProjectDraft.decode(Data(try aboutDraft.encoded()))
            check(aboutDecoded.useDeveloperIdentityInAbout == true, "project draft persists the developer identity About-screen checkbox")
            aboutDraft.useDeveloperIdentityInAbout = nil
            let legacyAbout = try ProjectDraft.decode(Data(try aboutDraft.encoded()))
            check(legacyAbout.useDeveloperIdentityInAbout == nil, "older project drafts without the About-screen checkbox decode with it off")
            check(DeveloperIdentityStore.aboutScreenInstruction == "Create an About screen with this identity and logo.", "developer About-screen prompt instruction is exact")
            let previousSettings = AISettingsStore.load()
            AISettingsStore.save(helperSettings)
            let storedHelper = AISettingsStore.load()
            check(storedHelper.helperProvider == .groq && storedHelper.helperModelID == "llama-3.3-70b-versatile", "AISettingsStore round-trips the helper model in non-secret settings JSON")
            AISettingsStore.save(previousSettings)
            var customHelper = AISettings(provider: .openAI, baseURL: AIProviderKind.openAI.defaultBaseURL, model: "gpt-4o")
            customHelper.setHelper(provider: .custom, model: "qwen2.5-coder", baseURL: "http://localhost:11434/v1")
            check(customHelper.helperValidationError(primaryToken: "") == nil, "keyless custom endpoint is accepted as a Fast Helper Model")
            customHelper.setHelper(provider: .custom, model: "qwen2.5-coder", baseURL: "not-a-url")
            check(customHelper.helperValidationError(primaryToken: "") != nil, "invalid helper base URL is rejected")
            var missingHelperModel = AISettings(provider: .openAI, baseURL: AIProviderKind.openAI.defaultBaseURL, model: "gpt-4o")
            missingHelperModel.helperProvider = .groq
            missingHelperModel.helperModelID = ""
            check(missingHelperModel.helperValidationError(primaryToken: "synthetic") != nil, "helper provider without a model ID is rejected")
            let sameProviderHelper = AISettings(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL, model: "primary", helperProvider: .groq, helperModelID: AIProviderKind.groq.defaultModel)
            check(sameProviderHelper.helperValidationError(primaryToken: "synthetic-same-provider-key") == nil, "helper on the primary provider uses the primary key")
        } catch {
            check(false, "helper persistence test failed: \(error)")
        }
        do {
            let smallColor = HelperTaskRouting.classifyEdit(prompt: "Change the text color to blue", fileCount: 4)
            let smallCopy = HelperTaskRouting.classifyEdit(prompt: "Rename the title to Daily Planner and adjust the subtitle text", fileCount: 4)
            let complexScreen = HelperTaskRouting.classifyEdit(prompt: "Add a new screen with SwiftData and navigation for tasks", fileCount: 4)
            let complexLeaderboard = HelperTaskRouting.classifyEdit(prompt: "Add a Leaderboard", fileCount: 4)
            let longPrompt = HelperTaskRouting.classifyEdit(prompt: String(repeating: "Adjust the spacing and typography details. ", count: 6), fileCount: 5)
            let twoFilesLong = HelperTaskRouting.classifyEdit(prompt: String(repeating: "Adjust the spacing and typography details. ", count: 4), fileCount: 2)
            check(smallColor.isSmall && smallCopy.isSmall, "short localized UI, color and text edits are classified as small for the Fast Helper")
            check(!complexScreen.isSmall && !complexLeaderboard.isSmall, "multi-screen, database, SwiftData, navigation and architecture edits stay on the primary model")
            check(!longPrompt.isSmall, "long broad edit prompts stay on the primary model")
            check(twoFilesLong.isSmall, "edits targeting at most two Swift files can use the Fast Helper")
        }

        do {
            let wasRouterEnabled = FreeModelRouterStore.isEnabled
            FreeModelRouterStore.setEnabled(false)
            FreeQuotaStore.resetAll()
            defer { FreeModelRouterStore.setEnabled(wasRouterEnabled); FreeQuotaStore.resetAll() }
            let helperModel = AIProviderKind.groq.defaultModel
            let primaryModel = "groq-primary-heavy"
            let helperSettings = AISettings(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL, model: primaryModel, helperProvider: .groq, helperModelID: helperModel)
            let editContext = ProjectAdaptContext(
                appName: "HelperFixture",
                bundleID: "com.example.HelperFixture",
                minimum: "18.0",
                devices: "iPhone",
                files: [AgentFile(path: "App/ContentView.swift", contents: "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Old\") } }")]
            )
            let helperConfig = URLSessionConfiguration.ephemeral
            helperConfig.protocolClasses = [MockURLProtocol.self]
            let helperSession = URLSession(configuration: helperConfig)
            let fourFilesPrimary = """
            ===FILE: App/ContentView.swift===
            import SwiftUI
            struct ContentView: View { var body: some View { Text("New") }
            ===END FILE===

            ===FILE: Models/Item.swift===
            import Foundation
            struct Item: Identifiable { let id = UUID(); let title: String }
            ===END FILE===

            ===FILE: Views/RowView.swift===
            import SwiftUI
            struct RowView: View { var body: some View { Text("Row") } }
            ===END FILE===

            ===FILE: Components/BadgeView.swift===
            import SwiftUI
            struct BadgeView: View { var body: some View { Text("Badge") } }
            ===END FILE===
            """
            let repairedContent = "===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text(\"New\") } }\n===END FILE==="

            // 1) Create with AI: <plan> and swiftc -parse repair use Fast Helper; 4-file generation uses Primary.
            var seenModels: [String] = []
            var helperPlanCalls = 0
            var helperRepairCalls = 0
            var primaryCalls = 0
            MockURLProtocol.handler = { request in
                let body = String(decoding: MockURLProtocol.body(of: request) ?? Data(), as: UTF8.self)
                let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
                let model = (json["model"] as? String) ?? ""
                let messages = (json["messages"] as? [[String: Any]] ?? []).compactMap { $0["content"] as? String }.joined(separator: "\n")
                if !model.isEmpty { seenModels.append(model) }
                var content = "Unexpected model request"
                if model == helperModel {
                    if messages.contains("planning helper") {
                        helperPlanCalls += 1
                        content = "<plan>\n- Update ContentView text\n- Keep the layout unchanged\n</plan>"
                    } else if messages.contains("Swift syntax repair helper") {
                        helperRepairCalls += 1
                        content = repairedContent
                    }
                } else if model == primaryModel {
                    primaryCalls += 1
                    content = fourFilesPrimary
                }
                let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, data)
            }
            let planLog = TestLog()
            let createdFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "HelperFixture"),
                prompt: "Build a simple notes app with a list",
                settings: helperSettings,
                token: "synthetic-groq-key",
                skills: [],
                session: helperSession,
                onOutput: { line in planLog.append(line) }
            )
            check(helperPlanCalls == 1 && helperRepairCalls == 1 && primaryCalls == 1, "Fast Helper handles <plan> and swiftc -parse repair while the primary model handles multi-file generation")
            check(createdFiles.count == 4 && createdFiles.first(where: { $0.path == "App/ContentView.swift" })?.contents.contains("New") == true, "files repaired by the Fast Helper are merged and returned")
            check(planLog.contains("Routing: <plan> via Fast Helper (Groq/\(helperModel))"), "Live log shows <plan> routing to the Fast Helper model")
            check(planLog.contains("Routing: Code generation via Primary (Groq/\(primaryModel))"), "Live log shows code generation routing to the Primary model")
            check(planLog.contains("Routing: swiftc -parse repair via Fast Helper (Groq/\(helperModel))"), "Live log shows swiftc -parse repair routing to the Fast Helper model")

            // 2) Small Edit with AI goes to Fast Helper only; complex edit stays on Primary.
            var smallHelperCalls = 0
            var smallPrimaryCalls = 0
            MockURLProtocol.handler = { request in
                let body = String(decoding: MockURLProtocol.body(of: request) ?? Data(), as: UTF8.self)
                let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
                let model = (json["model"] as? String) ?? ""
                var content = "Unexpected model request"
                if model == helperModel {
                    smallHelperCalls += 1
                    content = "===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Blue\") } }\n===END FILE==="
                } else if model == primaryModel {
                    smallPrimaryCalls += 1
                }
                let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, data)
            }
            let smallLog = TestLog()
            let smallFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "HelperFixture"),
                prompt: "Change the text color to blue",
                settings: helperSettings,
                token: "synthetic-groq-key",
                skills: [],
                session: helperSession,
                adaptContext: editContext,
                onOutput: { line in smallLog.append(line) }
            )
            check(smallHelperCalls == 1 && smallPrimaryCalls == 0, "small localized Edit with AI is routed to the Fast Helper model only")
            check(smallFiles.count == 1 && smallFiles[0].contents.contains("Blue"), "small edit result comes from the Fast Helper model")
            check(smallLog.contains("Routing: Small edit via Fast Helper (Groq/\(helperModel))"), "Live log shows Small edit routing to the Fast Helper model")

            var complexHelperCalls = 0
            var complexPrimaryCalls = 0
            MockURLProtocol.handler = { request in
                let body = String(decoding: MockURLProtocol.body(of: request) ?? Data(), as: UTF8.self)
                let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
                let model = (json["model"] as? String) ?? ""
                var content = "Unexpected model request"
                if model == helperModel {
                    complexHelperCalls += 1
                } else if model == primaryModel {
                    complexPrimaryCalls += 1
                    content = "===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Screen\") } }\n===END FILE==="
                }
                let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, data)
            }
            let complexLog = TestLog()
            _ = try await CodingAgent.generate(
                request: NewProjectRequest(name: "HelperFixture"),
                prompt: "Add a new screen with SwiftData and navigation for tasks",
                settings: helperSettings,
                token: "synthetic-groq-key",
                skills: [],
                session: helperSession,
                adaptContext: editContext,
                onOutput: { line in complexLog.append(line) }
            )
            check(complexHelperCalls == 0 && complexPrimaryCalls == 1, "complex multi-screen or SwiftData Edit with AI stays on the Primary model")
            check(complexLog.contains("Routing: Complex edit via Primary (Groq/\(primaryModel))"), "Live log shows Complex edit routing to the Primary model")

            // 3) Single-file Fix with AI compiler repair goes to Fast Helper.
            var repairHelperCalls = 0
            var repairPrimaryCalls = 0
            MockURLProtocol.handler = { request in
                let body = String(decoding: MockURLProtocol.body(of: request) ?? Data(), as: UTF8.self)
                let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
                let model = (json["model"] as? String) ?? ""
                var content = "Unexpected model request"
                if model == helperModel {
                    repairHelperCalls += 1
                    content = "===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Fixed\") } }\n===END FILE==="
                } else if model == primaryModel {
                    repairPrimaryCalls += 1
                }
                let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, data)
            }
            let singleError = [BuildCompilerError(filePath: "/tmp/HelperFixture/HelperFixture/App/ContentView.swift", relativePath: "HelperFixture/App/ContentView.swift", line: 2, column: 9, message: "cannot find 'Old' in scope")]
            let singleLog = TestLog()
            let repairedSingle = try await CodingAgent.repairBuildErrors(
                request: NewProjectRequest(name: "HelperFixture"),
                adaptContext: editContext,
                errors: singleError,
                settings: helperSettings,
                token: "synthetic-groq-key",
                skills: [],
                session: helperSession,
                onOutput: { line in singleLog.append(line) }
            )
            check(repairHelperCalls == 1 && repairPrimaryCalls == 0, "single-file Fix with AI compiler repairs route to the Fast Helper model")
            check(repairedSingle.count == 1 && repairedSingle[0].contents.contains("Fixed"), "single-file repair result comes from the Fast Helper model")
            check(singleLog.contains("Routing: Single-file repair via Fast Helper (Groq/\(helperModel))"), "Live log shows single-file repair routing to the Fast Helper model")

            // 4) Helper 429 on a small edit: mark quota and fall back seamlessly to Primary.
            FreeQuotaStore.resetAll()
            var fallbackHelperCalls = 0
            var fallbackPrimaryCalls = 0
            MockURLProtocol.handler = { request in
                let body = String(decoding: MockURLProtocol.body(of: request) ?? Data(), as: UTF8.self)
                let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
                let model = (json["model"] as? String) ?? ""
                var statusCode = 200
                var payload: [String: Any]
                if model == helperModel {
                    fallbackHelperCalls += 1
                    statusCode = 429
                    payload = ["error": ["message": "Rate limit exceeded: free tokens exhausted for helper"]]
                } else if model == primaryModel {
                    fallbackPrimaryCalls += 1
                    payload = ["choices": [["message": ["content": "===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Fallback\") } }\n===END FILE==="]]]]
                } else {
                    payload = ["choices": [["message": ["content": "Unexpected model request"]]]]
                }
                let data = try! JSONSerialization.data(withJSONObject: payload)
                let response = HTTPURLResponse(url: request.url!, statusCode: statusCode, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, data)
            }
            let fallbackLog = TestLog()
            let fallbackFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "HelperFixture"),
                prompt: "Change the text color to green",
                settings: helperSettings,
                token: "synthetic-groq-key",
                skills: [],
                session: helperSession,
                adaptContext: editContext,
                onOutput: { line in fallbackLog.append(line) }
            )
            check(fallbackHelperCalls == 1 && fallbackPrimaryCalls == 1, "when the Fast Helper is rate-limited the small edit falls back to the primary model without failing")
            check(fallbackFiles.count == 1 && fallbackFiles[0].contents.contains("Fallback"), "fallback to the primary model returns usable edited files")
            check(FreeQuotaStore.exhaustion(provider: .groq, model: helperModel, isFree: true) != nil, "a 429 from the Fast Helper is recorded in FreeQuota")
            check(fallbackLog.contains("Fast Helper request failed"), "a Fast Helper failure is logged in Live agent output")
            check(fallbackLog.contains("Routing: Small edit fallback via Primary (Groq/\(primaryModel))"), "fallback log shows the small edit falling back to the Primary model")
        } catch {
            check(false, "helper routing test failed: \(error)")
        }

        // Fix with AI: xcodebuild compiler error parsing, path filtering, dedupe, mock repair turn and backup restoration.
        let fixRoot = URL(fileURLWithPath: "/tmp/ios-builder-fix-fixture", isDirectory: true).standardizedFileURL
        let fixLog = """
        /tmp/ios-builder-fix-fixture/App/ContentView.swift:12:5: error: cannot find 'missing' in scope
        /tmp/ios-builder-fix-fixture/App/ContentView.swift:12:5: error: cannot find 'missing' in scope
        /tmp/ios-builder-fix-fixture/Views/Row.swift:7: error: missing return in closure
        /tmp/ios-builder-fix-fixture/App/Main.swift:3:1: fatal error: '#error' directive
        /Other/Project/App/ContentView.swift:1:1: error: outside the project
        /tmp/ios-builder-fix-fixture/App/../../../etc/Escape.swift:1:1: error: traversal
        /tmp/ios-builder-fix-fixture/App/Notes.txt:1:1: error: not a Swift file
        /tmp/ios-builder-fix-fixture/build/Generated.swift:2:2: error: build output
        /tmp/ios-builder-fix-fixture/.build/SwiftPM.swift:1:1: error: hidden build folder
        /tmp/ios-builder-fix-fixture/DerivedData/X.swift:1:1: error: derived data
        /tmp/ios-builder-fix-fixture/App/Warn.swift:1:1: warning: just a warning
        """
        let parsedErrors = BuildCompilerError.parse(fixLog, projectDirectory: fixRoot)
        check(parsedErrors.count == 3, "compiler error parser keeps only actionable Swift errors inside the project")
        check(parsedErrors.first?.filePath == fixRoot.appendingPathComponent("App/ContentView.swift").path && parsedErrors.first?.line == 12 && parsedErrors.first?.column == 5 && parsedErrors.first?.message == "cannot find 'missing' in scope", "compiler error parser extracts file, line, column and message")
        check(parsedErrors.contains { $0.relativePath == "Views/Row.swift" && $0.line == 7 && $0.column == nil && $0.message == "missing return in closure" }, "compiler error parser supports diagnostics without a column")
        check(parsedErrors.filter { $0.relativePath == "App/ContentView.swift" }.count == 1, "compiler error parser deduplicates identical diagnostics")
        check(!parsedErrors.contains { $0.relativePath.contains("..") || $0.relativePath.hasPrefix("/") || $0.relativePath.contains("Escape") }, "compiler error parser rejects path traversal and outside-project files")
        check(!parsedErrors.contains { $0.relativePath.contains("build/") || $0.relativePath.contains(".build") || $0.relativePath.contains("DerivedData") || $0.relativePath.contains("Notes.txt") || $0.relativePath.contains("Warn.swift") }, "compiler error parser excludes build folders, hidden folders, non-Swift and warnings")

        do {
            let fm = FileManager.default
            // Mock repair turn: provider returns only the corrected complete Swift file.
            FreeModelRouterStore.setEnabled(false)
            FreeQuotaStore.resetAll()
            let repairContent = "===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Fixed\") } }\n===END FILE==="
            let repairResponse = String(decoding: try JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["content": repairContent]]],
            ]), as: UTF8.self)
            var capturedRepairBody = ""
            MockURLProtocol.handler = { request in
                if request.httpMethod == "POST", request.url?.path.contains("chat/completions") == true {
                    capturedRepairBody = String(decoding: MockURLProtocol.body(of: request) ?? Data(), as: UTF8.self)
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, repairResponse.data(using: .utf8)!)
            }
            let repairConfig = URLSessionConfiguration.ephemeral
            repairConfig.protocolClasses = [MockURLProtocol.self]
            let repairSession = URLSession(configuration: repairConfig)
            let repairContext = ProjectAdaptContext(
                appName: "FixFixture",
                bundleID: "com.example.FixFixture",
                minimum: "18.0",
                devices: "iPhone",
                files: [
                    AgentFile(path: "App/ContentView.swift", contents: "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Before\") } }"),
                    AgentFile(path: "Views/Row.swift", contents: "import SwiftUI\nstruct Row: View { var body: some View { Text(\"Row\") } }"),
                ]
            )
            let diagnostics = [BuildCompilerError(filePath: fixRoot.appendingPathComponent("FixFixture/App/ContentView.swift").path, relativePath: "FixFixture/App/ContentView.swift", line: 3, column: 9, message: "cannot find 'missing' in scope")]
            let repairLog = TestLog()
            let repaired = try await CodingAgent.repairBuildErrors(
                request: NewProjectRequest(name: "FixFixture"),
                adaptContext: repairContext,
                errors: diagnostics,
                settings: AISettings(provider: .openRouter, baseURL: AIProviderKind.openRouter.defaultBaseURL, model: "z-ai/glm-5.3:free"),
                token: "synthetic-test-key-openrouter",
                skills: [],
                session: repairSession,
                onOutput: { line in repairLog.append(line) }
            )
            check(repaired.count == 1 && repaired[0].path == "App/ContentView.swift" && repaired[0].contents.contains("Fixed"), "repairBuildErrors returns only the corrected complete Swift file")
            check(repairLog.contains("fix 1 Swift compiler error"), "repairBuildErrors reports the repair task and error count")
            let repairRequestText: String = {
                if let data = capturedRepairBody.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let messages = json["messages"] as? [[String: Any]] {
                    return messages.compactMap { $0["content"] as? String }.joined(separator: "\n")
                }
                return capturedRepairBody
            }()
            check(repairRequestText.contains("App/ContentView.swift:3:9: error: cannot find 'missing' in scope"), "repairBuildErrors sends the exact compiler diagnostic to the provider")
            check(repairRequestText.contains("===FILE: App/ContentView.swift===") && repairRequestText.contains("Text(\"Before\")"), "repairBuildErrors sends the full existing source files to the provider")
            let validatedRepair = try CodingAgent.validateAdaptFiles(repaired, appName: "FixFixture")
            check(validatedRepair.count == 1, "repairBuildErrors patch passes path and Swift validation")
            var traversalRejected = false
            do {
                _ = try CodingAgent.validateAdaptFiles([AgentFile(path: "../Escape.swift", contents: "import Foundation\n")], appName: "FixFixture")
            } catch { traversalRejected = true }
            check(traversalRejected, "repair patch rejects path traversal")

            // Backup + revert restoration for the repaired file.
            let fixProject = fm.temporaryDirectory.appendingPathComponent("ios-builder-fixproject-\(UUID().uuidString)", isDirectory: true)
            let fixBackups = fm.temporaryDirectory.appendingPathComponent("ios-builder-fixbackups-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: fixProject); try? fm.removeItem(at: fixBackups) }
            let target = fixProject.appendingPathComponent("App/ContentView.swift")
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try repairContext.files[0].contents.write(to: target, atomically: true, encoding: .utf8)
            let backupDir = try ProjectBackupStore.beginBackup(projectFolder: fixProject, root: fixBackups)
            let rel = try ProjectBackupStore.backupFile(target, projectFolder: fixProject, backupDir: backupDir)
            try repaired[0].contents.write(to: target, atomically: true, encoding: .utf8)
            try ProjectBackupStore.saveManifest(ProjectEditBackup(id: backupDir.lastPathComponent, projectFolder: fixProject.path, createdAt: "2026-12-19T08:15:00Z", changedFiles: ["App/ContentView.swift"], createdFiles: [], overwrittenFiles: [rel], summary: "AI fix"), in: backupDir)
            check(try String(contentsOf: target, encoding: .utf8).contains("Fixed"), "mock repair patch is written to the project")
            _ = try ProjectBackupStore.revertLatest(projectFolder: fixProject, root: fixBackups)
            check(try String(contentsOf: target, encoding: .utf8).contains("Before"), "Revert AI Fix restores the original file from the backup")
        } catch {
            check(false, "repair/backup test failed: \(error)")
        }

        // Edit with AI: incremental file backup + one-click revert restores overwritten files and removes new ones.
        let editBackupRoot = FileManager.default.temporaryDirectory.appendingPathComponent("ios-builder-backups-\(UUID().uuidString)", isDirectory: true)
        let editProjectFolder = FileManager.default.temporaryDirectory.appendingPathComponent("ios-builder-editproject-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: editBackupRoot); try? FileManager.default.removeItem(at: editProjectFolder) }
        do {
            let fm = FileManager.default
            let contentView = editProjectFolder.appendingPathComponent("App/ContentView.swift")
            try fm.createDirectory(at: contentView.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Original\") } }\n".write(to: contentView, atomically: true, encoding: .utf8)
            let backupDir = try ProjectBackupStore.beginBackup(projectFolder: editProjectFolder, root: editBackupRoot)
            let backedUpRel = try ProjectBackupStore.backupFile(contentView, projectFolder: editProjectFolder, backupDir: backupDir)
            try "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Edited\") } }\n".write(to: contentView, atomically: true, encoding: .utf8)
            let newFile = editProjectFolder.appendingPathComponent("Views/LeaderboardView.swift")
            try fm.createDirectory(at: newFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "import SwiftUI\nstruct LeaderboardView: View { var body: some View { Text(\"Scores\") } }\n".write(to: newFile, atomically: true, encoding: .utf8)
            let manifest = ProjectEditBackup(id: backupDir.lastPathComponent, projectFolder: editProjectFolder.path, createdAt: "2026-12-19T07:30:00Z", changedFiles: ["App/ContentView.swift", "Views/LeaderboardView.swift"], createdFiles: ["Views/LeaderboardView.swift"], overwrittenFiles: [backedUpRel], summary: "test edit")
            try ProjectBackupStore.saveManifest(manifest, in: backupDir)
            check(ProjectBackupStore.latestBackup(forProjectFolder: editProjectFolder, root: editBackupRoot)?.manifest == manifest, "AI edit backup manifest is stored in the app-managed backup folder")
            let reverted = try ProjectBackupStore.revertLatest(projectFolder: editProjectFolder, root: editBackupRoot)
            let restoredText = try String(contentsOf: contentView, encoding: .utf8)
            check(restoredText.contains("Original") && !restoredText.contains("Edited") && reverted.restoredFiles == ["App/ContentView.swift"], "Revert Last AI Edit restores overwritten Swift files from the backup")
            check(!fm.fileExists(atPath: newFile.path) && reverted.removedFiles == ["Views/LeaderboardView.swift"], "Revert Last AI Edit removes files created by that edit")
            check(ProjectBackupStore.latestBackup(forProjectFolder: editProjectFolder, root: editBackupRoot) == nil, "a reverted backup is not offered again")
            var noBackupRejected = false
            do { _ = try ProjectBackupStore.revertLatest(projectFolder: editProjectFolder, root: editBackupRoot) } catch { noBackupRejected = true }
            check(noBackupRejected, "reverting without a backup reports a clear error")
        } catch {
            check(false, "backup/revert test failed: \(error)")
        }
        // Incremental edit syntax validation with swiftc -parse.
        let parseBad = await CodingAgent.swiftSyntaxIssue(for: [AgentFile(path: "App/Broken.swift", contents: "import SwiftUI\nstruct Broken: View { var body: some View {")])
        check(parseBad != nil, "swiftc -parse rejects a syntax error before any edit is written")
        let parseGood = await CodingAgent.swiftSyntaxIssue(for: [AgentFile(path: "App/Good.swift", contents: "import SwiftUI\nstruct Good: View { var body: some View { Text(\"ok\") } }")])
        check(parseGood == nil, "swiftc -parse accepts valid incremental Swift files")

        // Automatic task-sized version bumping: major for complex tasks, minor for localized/icon tasks.
        check(ProjectVersionResolver.bump("0.1.0", by: .minor) == "0.2.0", "minor task bump: 0.1.0 -> 0.2.0")
        check(ProjectVersionResolver.bump("0.1.0", by: .major) == "1.0.0", "major task bump: 0.1.0 -> 1.0.0")
        check(ProjectVersionResolver.bump("1.2.3", by: .minor) == "1.3.0", "minor task bump resets patch: 1.2.3 -> 1.3.0")
        check(ProjectVersionResolver.bump("1.2.3", by: .major) == "2.0.0", "major task bump resets minor and patch: 1.2.3 -> 2.0.0")
        check(ProjectVersionResolver.bump("2.1", by: .minor) == "2.2", "two-component version bump keeps two components")
        let smallTask = ProjectDraft.AdaptationSnapshot(prompt: "Change the button color to blue", date: "2026-12-19T09:00:00Z", files: ["ContentView.swift"])
        let complexTask = ProjectDraft.AdaptationSnapshot(prompt: "Add a new settings screen with SwiftData persistence and navigation to a new statistics screen", date: "2026-12-19T09:05:00Z", files: ["A.swift", "B.swift", "C.swift"])
        check(ProjectVersionResolver.versionApplyingRecordedTasks(from: "0.1.0", adaptations: [smallTask]) == "0.2.0", "legacy migration bumps minor for a small localized edit task")
        check(ProjectVersionResolver.versionApplyingRecordedTasks(from: "0.1.0", adaptations: [complexTask]) == "1.0.0", "legacy migration bumps major for a complex new-screen task")

        // Editing an existing project reads the current version (0.1.1) instead of a stale 0.1.0 draft/yml value.
        check(ProjectVersionResolver.newest(["0.1.0", "0.1.1"]) == "0.1.1", "project version resolver picks the current higher version 0.1.1 over 0.1.0")
        check(ProjectVersionResolver.newest(["0.1.10", "0.2.0"]) == "0.2.0", "project version resolver compares numeric version components")
        let pbxFixture = """
        MARKETING_VERSION = 0.1.0;
        MARKETING_VERSION = 0.1.1;
        OTHER_SETTING = YES;
        """
        let pbxVersions = ProjectVersionResolver.marketingVersions(inPbxproj: pbxFixture)
        check(pbxVersions == ["0.1.0", "0.1.1"] && ProjectVersionResolver.newest(pbxVersions + ["0.1.0"]) == "0.1.1", "project version resolver extracts MARKETING_VERSION from project.pbxproj and keeps 0.1.1")

        // Autosaved draft: continuous save so New Project work can be resumed later.
        let autosaveURL = FileManager.default.temporaryDirectory.appendingPathComponent("ios-builder-autosave-\(UUID().uuidString)/Autosave.iosproject")
        defer { try? FileManager.default.removeItem(at: autosaveURL.deletingLastPathComponent()) }
        let autosaveStore = DraftAutosaveStore(fileURL: autosaveURL)
        check(autosaveStore.load() == nil, "autosave store starts empty")
        do {
            try autosaveStore.write(draft)
            check(autosaveStore.load() == draft, "autosaved draft restores every field and icon preview")
            check(FileManager.default.fileExists(atPath: autosaveURL.path), "autosave writes the draft file for later continuation")
            autosaveStore.clear()
            check(autosaveStore.load() == nil && !FileManager.default.fileExists(atPath: autosaveURL.path), "autosave can be cleared after a project is created")
        } catch {
            check(false, "autosave store test failed: \(error)")
        }

        // NVIDIA NIM's free developer catalog is marked free even without per-model pricing/flags,
        // enabling Free models only and the auto-switch free-model router list.
        do {
            let nvConfig = URLSessionConfiguration.ephemeral
            nvConfig.protocolClasses = [MockURLProtocol.self]
            let nvSession = URLSession(configuration: nvConfig)
            MockURLProtocol.handler = { request in
                let payload = #"{"data":[{"id":"qwen/qwen4-35b-a3b"},{"id":"moonshotai/kimi-k3.1-pro"},{"id":"z-ai/glm-5.3-flash"},{"id":"nvidia/nemotron-3.5-decision-8b","supported_endpoints":["/v1/decisions","/v1/systemone"]},{"id":"nvidia/nv-embedqa-mistral-7b-v2","supported_endpoints":["/v1/embeddings"]},{"id":"nvidia/nemotron-3.5-lightning-30b-a3b"}]}"#
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, payload.data(using: .utf8)!)
            }
            let nvProbe = AISettings(provider: .nvidia, baseURL: AIProviderKind.nvidia.defaultBaseURL, model: "")
            let nvModels = try await ModelCatalog.fetchModels(settings: nvProbe, token: "synthetic-nvidia-key", session: nvSession)
            check(!nvModels.isEmpty && nvModels.allSatisfy { $0.isFree == true }, "NVIDIA NIM listed models are marked free so Free models only and auto-switch router work without per-model pricing")
            check(AIProviderKind.nvidia.catalogModelsAreFree && !AIProviderKind.groq.catalogModelsAreFree, "only NVIDIA NIM's free developer catalog is marked free without pricing")
            let nvIDs = Set(nvModels.map(\.id))
            check(nvIDs.contains("nvidia/nemotron-3.5-lightning-30b-a3b") && nvIDs.contains("z-ai/glm-5.3-flash"), "NVIDIA chat models remain selectable")
            check(!nvIDs.contains("nvidia/nemotron-3.5-decision-8b") && !nvIDs.contains("nvidia/nv-embedqa-mistral-7b-v2"), "NVIDIA non-chat models (supported_endpoints decisions/embeddings) are filtered out of model pickers")
            check(AIProviderKind.nvidia.modelSupportsChatEndpoint("nvidia/nemotron-3.5-lightning-30b-a3b") && !AIProviderKind.nvidia.modelSupportsChatEndpoint("nvidia/nemotron-3.5-decision-8b"), "NVIDIA decision models are rejected before calling /chat/completions")
            let nvHelperSettings = AISettings(provider: .deepSeek, baseURL: AIProviderKind.deepSeek.defaultBaseURL, model: "deepseek-flash", helperProvider: .nvidia, helperModelID: "nvidia/nemotron-3.5-decision-8b")
            check(nvHelperSettings.helperValidationError(primaryToken: "synthetic")?.contains("not a chat model") == true, "saving a non-chat NVIDIA decision model as Fast Helper is rejected with a clear message")
            let nvHelperResolution = HelperModelResolver.resolve(settings: nvHelperSettings, primaryToken: "synthetic")
            check(nvHelperResolution.route == nil && nvHelperResolution.reason?.contains("does not support /chat/completions") == true, "a previously saved non-chat NVIDIA helper model is skipped with a reason instead of sending a 404 request")
            let nv404 = ProviderHTTPError(status: 404, message: "Provider returned HTTP 404: 404 page not found", retryAfter: nil, rateLimitReset: nil, hasRateLimitHeaders: false, errorType: nil, providerCode: nil, bodyText: "404 page not found")
            FreeQuotaStore.resetAll()
            let nv404Exhaustion = FreeQuotaStore.recordFailure(AgentError.providerHTTP(nv404), provider: .nvidia, model: "nvidia/nemotron-3.5-decision-8b", isFreeModel: true)
            check(nv404Exhaustion?.kind == .modelUnavailable && nv404Exhaustion?.scope == .model, "a plain-text NVIDIA 404 page not found marks that model unavailable instead of retrying forever")
            FreeQuotaStore.resetAll()
        }

        // Helper-model timeout records a 5m model cooldown and falls back to the primary model.
        do {
            let wasRouterEnabled = FreeModelRouterStore.isEnabled
            FreeModelRouterStore.setEnabled(false)
            FreeQuotaStore.resetAll()
            defer { FreeModelRouterStore.setEnabled(wasRouterEnabled); FreeQuotaStore.resetAll() }
            let helperModel = AIProviderKind.groq.defaultModel
            let primaryModel = "groq-primary-heavy"
            let helperSettings = AISettings(provider: .groq, baseURL: AIProviderKind.groq.defaultBaseURL, model: primaryModel, helperProvider: .groq, helperModelID: helperModel)
            let editContext = ProjectAdaptContext(
                appName: "HelperTimeoutFixture",
                bundleID: "com.example.HelperTimeoutFixture",
                minimum: "18.0",
                devices: "iPhone",
                files: [AgentFile(path: "App/ContentView.swift", contents: "import SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Old\") } }")]
            )
            let helperConfig = URLSessionConfiguration.ephemeral
            helperConfig.protocolClasses = [MockURLProtocol.self]
            let helperSession = URLSession(configuration: helperConfig)
            let primaryFile = "===FILE: App/ContentView.swift===\nimport SwiftUI\nstruct ContentView: View { var body: some View { Text(\"Blue\") } }\n===END FILE==="
            var helperTimedOut = false
            var primaryCalled = false
            MockURLProtocol.handler = { request in
                let body = String(decoding: MockURLProtocol.body(of: request) ?? Data(), as: UTF8.self)
                let json = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] ?? [:]
                let model = (json["model"] as? String) ?? ""
                if model == helperModel {
                    helperTimedOut = true
                    throw URLError(.timedOut)
                }
                if model == primaryModel {
                    primaryCalled = true
                    let data = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": primaryFile]]]])
                    let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                    return (response, data)
                }
                throw URLError(.badServerResponse)
            }
            let helperTimeoutLog = TestLog()
            let fallbackFiles = try await CodingAgent.generate(
                request: NewProjectRequest(name: "HelperTimeoutFixture"),
                prompt: "Change the text color to blue",
                settings: helperSettings,
                token: "synthetic-groq-key",
                skills: [],
                session: helperSession,
                adaptContext: editContext,
                onOutput: { line in helperTimeoutLog.append(line) }
            )
            check(helperTimedOut && primaryCalled, "Fast Helper timeout falls back to the primary model")
            check(fallbackFiles.contains { $0.path == "App/ContentView.swift" && $0.contents.contains("Blue") }, "primary model result is returned after a Fast Helper timeout")
            check(helperTimeoutLog.contains("Timeout from Groq/\(helperModel) — marking 5m cooldown and falling back to the primary model…"), "Fast Helper timeout is logged clearly in Live agent output")
            check(helperTimeoutLog.contains("Routing: Small edit fallback via Primary (Groq/\(primaryModel))"), "Fast Helper timeout falls back to Primary routing")
            check(FreeQuotaStore.exhaustion(provider: .groq, model: helperModel, isFree: true)?.kind == .timeout, "Fast Helper timeout records a temporary model cooldown")
        }

        // CodingAgent injects the reference binary analysis into the system prompt with clean-room instructions.
        do {
            let wasRouterEnabled = FreeModelRouterStore.isEnabled
            FreeModelRouterStore.setEnabled(false)
            FreeQuotaStore.resetAll()
            defer { FreeModelRouterStore.setEnabled(wasRouterEnabled); FreeQuotaStore.resetAll() }
            let refFiles = """
            ===FILE: App/ContentView.swift===
            import SwiftUI
            struct ContentView: View { var body: some View { Text("Ref test") } }
            ===END FILE===
            ===FILE: Models/Item.swift===
            import Foundation
            struct Item { let id: Int }
            ===END FILE===
            ===FILE: Views/ItemView.swift===
            import SwiftUI
            struct ItemView: View { var body: some View { Text("Item") } }
            ===END FILE===
            ===FILE: Store/ItemStore.swift===
            import Foundation
            import Observation
            @Observable final class ItemStore { var items: [Item] = [] }
            ===END FILE===
            """
            var capturedMessages: [String] = []
            let refConfig = URLSessionConfiguration.ephemeral
            refConfig.protocolClasses = [MockURLProtocol.self]
            let refSession = URLSession(configuration: refConfig)
            MockURLProtocol.handler = { request in
                let json = (try? JSONSerialization.jsonObject(with: MockURLProtocol.body(of: request) ?? Data())) as? [String: Any] ?? [:]
                capturedMessages = (json["messages"] as? [[String: Any]] ?? []).compactMap { $0["content"] as? String }
                let responseBody = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["role": "assistant", "content": refFiles]]]])
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, responseBody)
            }
            let refLog = TestLog()
            let refOutput = try await CodingAgent.generate(
                request: NewProjectRequest(name: "RefTest"),
                prompt: "Build a small original notes app",
                settings: AISettings(provider: .deepSeek, baseURL: AIProviderKind.deepSeek.defaultBaseURL, model: "deepseek-flash"),
                token: "synthetic-deepseek-key",
                skills: [],
                session: refSession,
                referenceAnalysisContext: "=== REFERENCE BINARY ANALYSIS ===\nBundle ID: com.example.Reference\nViews: LoginView",
                onOutput: { line in refLog.append(line) }
            )
            check(refOutput.count == 4, "reference-analysis generation returns files")
            let systemText = capturedMessages.joined(separator: "\n---\n")
            check(systemText.contains("=== REFERENCE BINARY ANALYSIS — FUNCTIONAL REFERENCE ONLY ===") && systemText.contains("Bundle ID: com.example.Reference"), "reference analysis block is injected into the prompt")
            check(systemText.contains("@Observable, NavigationStack and iPhone Duo") && systemText.contains("Do not copy protected assets"), "reference prompt includes clean-room and iOS 18 SwiftUI instructions")
            check(refLog.contains("Reference app analysis:") && refLog.contains("characters included in the prompt"), "reference analysis injection is logged in Live agent output")
        }

        // BinaryInspector reference context, bundle analysis, link/Swift demangle and FairPlay detection.
        do {
            let sample = BinaryInspectionReport(
                inputKind: .appBundle,
                inputPath: "/tmp/RefDemo.app",
                appName: "RefDemo",
                bundleID: "com.example.RefDemo",
                displayName: "Ref Demo",
                version: "1.2.3",
                build: "7",
                minimumOSVersion: "18.0",
                appTransportSecurity: "NSAllowsArbitraryLoads=true",
                privacyUsageDescriptions: ["NSCameraUsageDescription"],
                urlSchemes: ["refdemo"],
                embeddedFrameworks: ["Firebase"],
                linkedLibraries: ["/usr/lib/libSystem.B.dylib", "@rpath/Firebase.framework/Firebase"],
                thirdPartyLibraries: ["@rpath/Firebase.framework/Firebase"],
                cryptid: 0,
                exportedSymbols: ["RefDemo.AccountStore", "RefDemo.LoginView.body.getter"],
                urls: ["https://api.example.com/v1"],
                apiPaths: ["/api/v1/login"],
                jsonKeys: ["accessToken", "refreshToken"],
                viewNames: ["LoginView", "Main.storyboard"],
                errorMessages: ["Login failed: invalid password"],
                notes: []
            )
            let fullContext = sample.formattedContext()
            check(fullContext.hasPrefix("=== REFERENCE BINARY ANALYSIS ==="), "formattedContext starts with the REFERENCE BINARY ANALYSIS header")
            check(fullContext.contains("Bundle ID: com.example.RefDemo") && fullContext.contains("FairPlay DRM: not encrypted (cryptid 0)"), "formattedContext includes bundle ID and FairPlay status")
            check(fullContext.contains("Third-party linked libraries (1)") && fullContext.contains("API paths (1)") && fullContext.contains("/api/v1/login"), "formattedContext includes linked libraries and API paths")
            check(fullContext.contains("Views / storyboards (2)") && fullContext.contains("LoginView"), "formattedContext includes detected views")
            check(fullContext.count <= 7000, "formattedContext default budget stays within 7000 characters")
            let tight = sample.formattedContext(maxCharacters: 220)
            check(tight.count <= 220, "formattedContext enforces a strict maxCharacters limit")
            check(tight.hasPrefix("=== REFERENCE BINARY ANALYSIS ==="), "formattedContext keeps the header even when truncated")
            let tiny = sample.formattedContext(maxCharacters: 40)
            check(tiny.count <= 40, "formattedContext enforces very small limits")
        }

        do {
            // Build a tiny .app bundle around /usr/bin/true and inspect it with the real Apple CLI tools.
            let fm = FileManager.default
            let scratch = fm.temporaryDirectory.appendingPathComponent("binary-inspector-test-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: scratch) }
            let app = scratch.appendingPathComponent("RefDemo.app", isDirectory: true)
            try fm.createDirectory(at: app, withIntermediateDirectories: true)
            let binarySource = fm.fileExists(atPath: "/usr/bin/true") ? "/usr/bin/true" : "/bin/ls"
            let binaryDest = app.appendingPathComponent("RefDemo")
            try fm.copyItem(atPath: binarySource, toPath: binaryDest.path)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryDest.path)
            let infoPlist: [String: Any] = [
                "CFBundleIdentifier": "com.example.RefDemo",
                "CFBundleDisplayName": "Ref Demo",
                "CFBundleName": "RefDemo",
                "CFBundleExecutable": "RefDemo",
                "CFBundleShortVersionString": "1.2.3",
                "CFBundleVersion": "7",
                "MinimumOSVersion": "18.0",
                "NSAppTransportSecurity": ["NSAllowsArbitraryLoads": true],
                "NSCameraUsageDescription": "Camera is used to scan codes in the reference demo.",
                "CFBundleURLTypes": [["CFBundleURLSchemes": ["refdemo"]]],
            ]
            let plistData = try PropertyListSerialization.data(fromPropertyList: infoPlist, format: .xml, options: 0)
            try plistData.write(to: app.appendingPathComponent("Info.plist"))
            let linkedFrameworks = app.appendingPathComponent("Frameworks", isDirectory: true)
            try fm.createDirectory(at: linkedFrameworks.appendingPathComponent("FakeSDK.framework", isDirectory: true), withIntermediateDirectories: true)
            let inspectorLog = TestLog()
            let report = try await BinaryInspector(log: { line in inspectorLog.append(line) }).inspect(url: app)
            check(report.inputKind == .appBundle && report.appName == "RefDemo" && report.bundleID == "com.example.RefDemo", "BinaryInspector reads Info.plist name and bundle ID from a .app bundle")
            check(report.version == "1.2.3" && report.build == "7" && report.minimumOSVersion == "18.0", "BinaryInspector reads version, build and minimum OS from Info.plist")
            check(report.privacyUsageDescriptions.contains("NSCameraUsageDescription") && report.urlSchemes == ["refdemo"], "BinaryInspector reads privacy usage descriptions and URL schemes")
            check(report.appTransportSecurity?.contains("NSAllowsArbitraryLoads=true") == true, "BinaryInspector summarizes App Transport Security from Info.plist")
            check(report.embeddedFrameworks == ["FakeSDK"], "BinaryInspector lists embedded Frameworks/*.framework bundles")
            check(report.cryptid == 0 && !report.isFairPlayEncrypted, "BinaryInspector FairPlay check reports cryptid 0 for an unencrypted local build")
            check(!report.linkedLibraries.isEmpty, "BinaryInspector lists linked libraries via otool -L")
            check(inspectorLog.contains("Reading Info.plist…") && inspectorLog.contains("Checking FairPlay encryption…") && inspectorLog.contains("Running otool -L") && inspectorLog.contains("Running nm") && inspectorLog.contains("Running strings"), "BinaryInspector streams step logs to the live console callback")
            check(report.formattedContext(maxCharacters: 2500).contains("Bundle ID: com.example.RefDemo"), "BinaryInspector report formats a compact reference context")
            check(BinaryInspector.parseCryptid(fromLoadCommands: "Load command 1\n      cmd LC_ENCRYPTION_INFO_64\n    cryptid 1\n    cryptoff 16384\n") == 1, "parseCryptid detects cryptid 1 (FairPlay encrypted)")
            check(BinaryInspector.parseCryptid(fromLoadCommands: "Load command 1\n      cmd LC_ENCRYPTION_INFO_64\n    cryptid 0\n    cryptoff 0\n") == 0, "parseCryptid detects cryptid 0 (unencrypted)")
            do {
                _ = try await BinaryInspector().inspect(url: app.appendingPathComponent("missing-binary"))
                check(false, "missing binary should fail inspection")
            } catch {
                check(!error.localizedDescription.isEmpty, "missing reference input fails with a clear error")
            }
            do {
                let textFile = scratch.appendingPathComponent("notes.txt")
                try "not a Mach-O binary".write(to: textFile, atomically: true, encoding: .utf8)
                _ = try await BinaryInspector().inspect(url: textFile)
                check(false, "non-Mach-O input should fail inspection")
            } catch {
                if case BinaryInspectorError.unsupportedInput = error {
                    check(true, "non-Mach-O reference input is rejected with an unsupported-input error")
                } else {
                    check(false, "non-Mach-O input failed with the wrong error: \(error.localizedDescription)")
                }
            }
        }

        // Five new free-tier-capable providers: metadata, base URLs, token accounts, free routing and live model catalogs.
        do {
            let newProviders: [(kind: AIProviderKind, name: String, base: String)] = [
                (.zhipuAI, "Zhipu AI (Z.ai)", "https://z.ai"),
                (.cloudflareWorkersAI, "Cloudflare Workers AI", "https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1"),
                (.cohere, "Cohere", "https://api.cohere.ai/compatibility/v1"),
                (.huggingFace, "Hugging Face Inference", "https://huggingface.co"),
                (.siliconFlow, "SiliconFlow", "https://siliconflow.com"),
            ]
            let sweepProviders = Set(AIProviderKind.allCases.filter { $0.supportsFreeTierFallback })
            for item in newProviders {
                check(item.kind.rawValue == item.name, "\(item.name) provider raw value matches")
                check(item.kind.defaultBaseURL == item.base, "\(item.name) default base URL matches")
                check(item.kind.apiFormat == .openAI, "\(item.name) uses OpenAI-compatible API format")
                check(item.kind.requiresKey && item.kind.defaultModel.isEmpty, "\(item.name) requires an API key and has no guessed default model")
                check(item.kind.supportsFreeTierFallback && sweepProviders.contains(item.kind), "\(item.name) is included in the automatic cross-provider free sweep")
                let syntheticKey = "synthetic-\(item.kind.rawValue)-token"
                check(AITokenStore.save(syntheticKey, account: item.kind.rawValue), "\(item.name) token saves under its provider raw key")
                check(AITokenStore.read(account: item.kind.rawValue) == syntheticKey, "\(item.name) token is stored/read via ai-tokens.json account key")
                AITokenStore.delete(account: item.kind.rawValue)
                check(AITokenStore.read(account: item.kind.rawValue) == nil, "\(item.name) token can be deleted from the protected token file")
            }
            check(AIProviderKind.cloudflareWorkersAI.defaultBaseURL.contains(AIProviderKind.cloudflareAccountPlaceholder), "Cloudflare base URL shows the {account_id} placeholder")
            check(AIProviderKind.cloudflareWorkersAI.baseURLHint.contains("{account_id}"), "Cloudflare base URL hint explains replacing {account_id}")
            var cfSettings = AISettings(provider: .cloudflareWorkersAI, baseURL: AIProviderKind.cloudflareWorkersAI.defaultBaseURL, model: "@cf/meta/llama-3.3-70b-instruct-fp8-fast")
            check(cfSettings.validationError(token: "synthetic-cf-token")?.contains("{account_id}") == true, "Cloudflare validation asks the user to replace {account_id}")
            cfSettings.baseURL = cfSettings.baseURL.replacingOccurrences(of: "{account_id}", with: "0123456789abcdef")
            check(cfSettings.validationError(token: "synthetic-cf-token") == nil, "Cloudflare validation accepts a base URL with a real account ID")
            check(AIProviderKind.cloudflareWorkersAI.supportsRouterWithoutPricing && AIProviderKind.cohere.supportsRouterWithoutPricing && AIProviderKind.huggingFace.supportsRouterWithoutPricing, "Cloudflare, Cohere and Hugging Face allow router picks without per-model pricing")
            check(!AIProviderKind.zhipuAI.supportsRouterWithoutPricing && !AIProviderKind.siliconFlow.supportsRouterWithoutPricing, "Zhipu and SiliconFlow use free-only pricing/flags instead of unpriced router mode")
            let emptyRouting = AgentRoutingPlan(enabled: true, routerModels: [], crossProviderEnabled: true)
            check(HelperModelResolver.looksFree(provider: .cloudflareWorkersAI, model: "@cf/meta/llama-3.3-70b-instruct-fp8-fast", routing: emptyRouting), "unpriced free-tier providers are treated as free for router sweeps")
            check(HelperModelResolver.looksFree(provider: .zhipuAI, model: "glm-4.7-flash", routing: emptyRouting), "Zhipu Flash models are treated as free")
            check(!HelperModelResolver.looksFree(provider: .zhipuAI, model: "glm-4.6", routing: emptyRouting), "Zhipu non-Flash models are not guessed free")
        }

        do {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.protocolClasses = [MockURLProtocol.self]
            let liveSession = URLSession(configuration: cfg)
            MockURLProtocol.handler = { request in
                let host = request.url?.host ?? ""
                let body: String
                switch host {
                case "z.ai":
                    body = #"{"data":[{"id":"glm-4.7-flash"},{"id":"glm-4.5-flash"},{"id":"glm-4.6"},{"id":"embedding-3"}]}"#
                case "siliconflow.com":
                    body = #"{"data":[{"id":"Qwen/Qwen3-8B","pricing":{"prompt":"0","completion":"0"}},{"id":"deepseek-ai/DeepSeek-V3","pricing":{"prompt":"0.0001","completion":"0.0001"}},{"id":"BAAI/bge-m3"},{"id":"black-forest-labs/FLUX.1-schnell"}]}"#
                case "api.cloudflare.com":
                    body = #"{"data":[{"id":"@cf/meta/llama-3.3-70b-instruct-fp8-fast"},{"id":"@cf/baai/bge-large-en-v1.5"}]}"#
                case "api.cohere.ai":
                    body = #"{"data":[{"id":"command-a-03-2025"},{"id":"embed-english-v3.0"}]}"#
                case "huggingface.co":
                    body = #"{"data":[{"id":"meta-llama/Llama-3.3-70B-Instruct"},{"id":"BAAI/bge-large-en-v1.5"}]}"#
                default:
                    body = #"{"data":[]}"#
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (response, body.data(using: .utf8)!)
            }
            let zhipuModels = try await ModelCatalog.fetchModels(settings: AISettings(provider: .zhipuAI, baseURL: "https://z.ai", model: ""), token: "synthetic-zhipu", session: liveSession)
            check(zhipuModels.contains { $0.id == "glm-4.7-flash" && $0.isFree == true } && zhipuModels.contains { $0.id == "glm-4.5-flash" && $0.isFree == true }, "Zhipu Flash models are marked free for Free models only")
            check(zhipuModels.contains { $0.id == "glm-4.6" && $0.isFree == nil } && !zhipuModels.contains { $0.id == "embedding-3" }, "Zhipu non-Flash models are unknown-free and embedding models are filtered out")
            let siliconModels = try await ModelCatalog.fetchModels(settings: AISettings(provider: .siliconFlow, baseURL: "https://siliconflow.com", model: ""), token: "synthetic-silicon", session: liveSession)
            check(siliconModels.contains { $0.id == "Qwen/Qwen3-8B" && $0.isFree == true } && siliconModels.contains { $0.id == "deepseek-ai/DeepSeek-V3" && $0.isFree == false }, "SiliconFlow $0 pricing marks free models and paid pricing marks non-free models")
            check(!siliconModels.contains { $0.id.lowercased().contains("bge") || $0.id.lowercased().contains("flux") }, "SiliconFlow embedding and image models are filtered out")
            let cfFixedBase = AIProviderKind.cloudflareWorkersAI.defaultBaseURL.replacingOccurrences(of: "{account_id}", with: "0123456789abcdef")
            let cloudflareModels = try await ModelCatalog.fetchModels(settings: AISettings(provider: .cloudflareWorkersAI, baseURL: cfFixedBase, model: ""), token: "synthetic-cf", session: liveSession)
            check(!cloudflareModels.isEmpty && cloudflareModels.allSatisfy { $0.isFree == nil }, "Cloudflare models load without per-model pricing so Free models only shows the unavailable note")
            check(!cloudflareModels.contains { $0.id.lowercased().contains("bge") }, "Cloudflare embedding models are filtered out")
            let cohereModels = try await ModelCatalog.fetchModels(settings: AISettings(provider: .cohere, baseURL: AIProviderKind.cohere.defaultBaseURL, model: ""), token: "synthetic-cohere", session: liveSession)
            check(!cohereModels.isEmpty && cohereModels.allSatisfy { $0.isFree == nil } && !cohereModels.contains { $0.id.contains("embed") }, "Cohere loads chat models without pricing and filters embeddings")
            let hfModels = try await ModelCatalog.fetchModels(settings: AISettings(provider: .huggingFace, baseURL: AIProviderKind.huggingFace.defaultBaseURL, model: ""), token: "synthetic-hf", session: liveSession)
            check(!hfModels.isEmpty && hfModels.allSatisfy { $0.isFree == nil } && !hfModels.contains { $0.id.contains("bge") }, "Hugging Face loads chat models without pricing and filters embeddings")
        }

        AITokenStore.delete(account: "mcp.context7")
        for server in MCPStore.load() where !server.builtIn { AITokenStore.delete(account: server.tokenAccount) }
        PaidTierStore.clear()
        defaults.removeObject(forKey: MCPStore.storageKey)
        defaults.removeObject(forKey: MCPStore.useKey)

        for key in ["ai.freeModelRouter.v1", "ai.autoSwitchFreeModels.v1", "ai.crossProviderFreeModels.v1", "ai.freeQuota.v1", "ai.freeModelsOnly.v1", "ai.freeLLMCatalog.v1", "ai.freeModelHealth.v1", "ai.freeUsage.v1", "ai.freeFirstPool.v1", "ai.autoPaidAfterFree.v1"] {
            defaults.removeObject(forKey: key)
        }

        if failures > 0 {
            print("\n\(failures) test(s) failed")
            exit(1)
        }
        print("\nAll quota and router tests passed.")
    }
}

private extension ProviderHTTPError {
    func with(status: Int) -> ProviderHTTPError {
        ProviderHTTPError(status: status, message: message, retryAfter: retryAfter, rateLimitReset: rateLimitReset, hasRateLimitHeaders: hasRateLimitHeaders, errorType: errorType, providerCode: providerCode, bodyText: bodyText)
    }
}
