import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct GeneratedAppIcon {
    let pngData: Data
    let prompt: String
    let generatorURL: URL
    let provider: String
}

/// Which free image service creates the app icon.
enum IconGeneratorChoice: String, CaseIterable, Identifiable {
    /// Nano Banana when a free Google AI Studio key is saved, else Pollinations.
    case auto
    /// Google Gemini image model ("Nano Banana") — needs the free Google AI
    /// Studio key saved under Settings → AI → Google Gemini.
    case nanoBanana
    /// Keyless Pollinations (Sana) or Flux with a saved Pollinations key.
    case pollinations

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto (best free)"
        case .nanoBanana: return "Nano Banana (Gemini)"
        case .pollinations: return "Pollinations (free)"
        }
    }
}

enum AppIconGeneratorError: LocalizedError {
    case missingDescription
    case invalidPromptURL
    case serviceError(String)
    case invalidImage(String)
    case processingFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingDescription:
            return "Describe the app icon before turning on the free icon generator."
        case .invalidPromptURL:
            return "Could not build the free image-generator request."
        case .serviceError(let message):
            return "The free icon generator failed: \(message)"
        case .invalidImage(let message):
            return "The free icon generator did not return a usable image: \(message)"
        case .processingFailed(let message):
            return "Could not prepare the app icon: \(message)"
        }
    }
}

/// Generates an iOS 26+ app icon with the free, keyless Pollinations image
/// service, then normalizes it to Apple's icon rules: 1024×1024 square PNG,
/// full-bleed (no rounded corners — the system applies the squircle mask),
/// sRGB, no transparency/alpha channel and no text.
enum AppIconGenerator {
    static let outputSize = 1024
    static let iconFileName = "AppIcon-1024.png"
    static let defaultAppIconResourceName = "DefaultAppIcon"

    /// Bundled fallback icon used when no custom icon is selected, generated or
    /// supplied. Returns nil only if the resource is missing or not a valid
    /// 1024×1024 opaque PNG.
    static func defaultAppIconPNG(bundle: Bundle = .main) -> Data? {
        guard let url = bundle.url(forResource: defaultAppIconResourceName, withExtension: "png"),
              let data = try? Data(contentsOf: url),
              isUsableIconPNG(data) else { return nil }
        return data
    }
    static let endpoint = "https://image.pollinations.ai/prompt/"
    static let authenticatedEndpoint = "https://gen.pollinations.ai/image/"
    static let pollinationsProviderName = "Pollinations (free Sana, keyless)"
    static let pollinationsFluxProviderName = "Pollinations Flux (saved API key)"
    static let nanoBananaProviderName = "Nano Banana (Gemini free tier)"
    static let aiHordeProviderName = "AI Horde (free fallback)"
    static let aiHordeSubmitURL = URL(string: "https://aihorde.net/api/v2/generate/async")!
    static let aiHordeAnonymousKey = "0000000000"
    static let aiHordeClientAgent = "iOSBuildAssistant:1.18.3:https://github.com/jphermans/ios-build-assistant"
    /// Google Gemini image model ids tried in order; the older id stays first
    /// so existing installs keep working, and newer Nano Banana ids are used
    /// only when the older one is retired (HTTP 404).
    static let geminiImageModels = ["gemini-2.5-flash-image", "gemini-nano-banana-2.1", "gemini-nano-banana-3"]

    /// Builds a prompt that follows Apple's Icon Composer / iOS 26 guidance:
    /// a bold, centered, full-bleed symbol without baked-in text, borders or
    /// rounded corners, with simple shapes that read well at small sizes.
    static func iconPrompt(for description: String, appName: String) -> String {
        // Keep the user's description first and never feed the app name to the
        // image model: image models often render an app name as literal text in
        // the artwork, which breaks the "no text" icon rule and buries the
        // requested subject under Apple-style boilerplate.
        _ = appName
        let cleaned = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return "App icon illustration of \(cleaned). One centered bold symbol, simple flat vector shapes, clean solid background, high contrast, crisp edges, generous safe margin, legible at small sizes, no text, no letters, no numbers, no words, no watermark, no signature, no border, no frame, no rounded corners, no phone or device mockup, square 1:1 composition."
    }

    /// Keyless free endpoint. Pollinations serves the small `sana` model for
    /// unauthenticated requests (one image per 45 seconds per network); the
    /// `model` query parameter is explicit so the request reflects reality.
    static func requestURL(for prompt: String, seed: UInt64, model: String = "sana") throws -> URL {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#&=%+"))
        guard let encoded = prompt.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "\(endpoint)\(encoded)?width=1024&height=1024&seed=\(seed)&model=\(model)") else {
            throw AppIconGeneratorError.invalidPromptURL
        }
        return url
    }

    /// Authenticated Pollinations endpoint using the Flux model. Used when the
    /// user has saved a Pollinations API key in Settings → AI; Flux follows the
    /// requested subject/style much more closely than the keyless Sana model.
    static func authenticatedRequestURL(for prompt: String, seed: UInt64, model: String = "flux") throws -> URL {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#&=%+"))
        guard let encoded = prompt.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "\(authenticatedEndpoint)\(encoded)?width=1024&height=1024&seed=\(seed)&model=\(model)") else {
            throw AppIconGeneratorError.invalidPromptURL
        }
        return url
    }

    /// Resolves an optional Pollinations API key saved in AI Settings.
    static func storedPollinationsKey() -> String {
        let key = AITokenStore.token(provider: .pollinations, baseURL: AIProviderKind.pollinations.defaultBaseURL)
        return key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Resolves the Google Gemini API key saved in AI Settings (Settings → AI,
    /// provider Google Gemini). A free key from aistudio.google.com is enough
    /// for the Nano Banana free tier.
    static func storedGeminiKey() -> String {
        let key = AITokenStore.token(provider: .google, baseURL: AIProviderKind.google.defaultBaseURL)
        return key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// POST body for the Gemini generateContent image request (Nano Banana).
    static func geminiImagePayload(prompt: String) -> Data {
        let body: [String: Any] = [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["responseModalities": ["TEXT", "IMAGE"]]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    /// Request for the Gemini image model; the key travels in the standard
    /// `x-goog-api-key` header and never in the URL.
    static func geminiImageRequest(model: String, prompt: String, apiKey: String) throws -> URLRequest {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent") else {
            throw AppIconGeneratorError.invalidPromptURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = geminiImagePayload(prompt: prompt)
        return request
    }

    /// Extracts the generated PNG from a Gemini generateContent response
    /// (base64 `inlineData.data` in the first candidate's parts). Returns nil
    /// when the response carries no image (text-only answer, error payload).
    static func parseGeminiImageResponse(_ data: Data) -> Data? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        guard let candidates = object["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else { return nil }
        for part in parts {
            if let inline = part["inlineData"] as? [String: Any],
               let base64 = inline["data"] as? String,
               let mimeType = inline["mimeType"] as? String,
               mimeType.hasPrefix("image/"),
               let decoded = Data(base64Encoded: base64), !decoded.isEmpty {
                return decoded
            }
        }
        return nil
    }

    /// Lower-budget anonymous AI Horde request. 512×512 / 10 steps with a
    /// community SDXL/SD model fits the anonymous kudos allowance; larger
    /// Flux requests are rejected with KudosUpfront and 1024×1024 is produced
    /// by normalizeIcon's high-quality upscale anyway.
    static func aiHordePayload(prompt: String) -> [String: Any] {
        let negative = "text, letters, words, watermark, signature, border, frame, rounded corners, blurry, low quality, deformed, photo, 3d render"
        return [
            "prompt": prompt + " ### " + negative,
            "negative_prompt": negative,
            "params": [
                "width": 512,
                "height": 512,
                "steps": 10,
                "cfg_scale": 5,
                "sampler_name": "k_euler",
                "karras": false
            ],
            "models": [
                "AlbedoBase XL (SDXL)",
                "stable_diffusion"
            ],
            "nsfw": false,
            "r2": true,
            "shared": false,
            "replacement_filter": true
        ]
    }

    static func seed(for prompt: String) -> UInt64 {
        var hash: UInt64 = 1469598103934665603
        for byte in prompt.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash % 1_000_000
    }

    /// Downloads a free generated icon and normalizes it to an opaque 1024×1024
    /// PNG. Nano Banana (the Gemini image model) is used when chosen — or
    /// automatically when a free Google AI Studio key is saved — and falls back
    /// to Pollinations (free and keyless) and the anonymous AI Horde service,
    /// so no configured provider token is ever strictly required.
    static func generate(
        description: String,
        appName: String,
        seedOverride: UInt64? = nil,
        session: URLSession? = nil,
        pollinationsKey: String? = nil,
        geminiKey: String? = nil,
        generator: IconGeneratorChoice = .auto,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> GeneratedAppIcon {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { throw AppIconGeneratorError.missingDescription }
        let prompt = iconPrompt(for: trimmed, appName: appName)
        let iconSeed = seedOverride ?? seed(for: appName + "|" + trimmed)
        let activeSession = try makeSession(session)
        let resolvedKey = (pollinationsKey ?? storedPollinationsKey()).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedGeminiKey = (geminiKey ?? storedGeminiKey()).trimmingCharacters(in: .whitespacesAndNewlines)
        let wantsNanoBanana: Bool
        switch generator {
        case .auto: wantsNanoBanana = !resolvedGeminiKey.isEmpty
        case .nanoBanana: wantsNanoBanana = true
        case .pollinations: wantsNanoBanana = false
        }
        if wantsNanoBanana {
            if resolvedGeminiKey.isEmpty {
                throw AppIconGeneratorError.serviceError("Nano Banana needs your free Google AI Studio key — save it in Settings → AI under the Google Gemini provider (aistudio.google.com, no credit card), or switch the icon generator back to Pollinations (free).")
            }
            do {
                onProgress?("Generating the icon with Nano Banana (Gemini free tier)…")
                return try await generateWithNanoBanana(prompt: prompt, apiKey: resolvedGeminiKey, session: activeSession)
            } catch let nanoBananaError {
                onProgress?("Nano Banana failed (\(nanoBananaError.localizedDescription)) — falling back to the free Pollinations service…")
                do {
                    return try await generateWithPollinations(prompt: prompt, seed: iconSeed, session: activeSession, apiKey: resolvedKey.isEmpty ? "" : resolvedKey, onProgress: onProgress)
                } catch let pollinationsError {
                    do {
                        onProgress?("Free image service unavailable — trying the anonymous AI Horde fallback…")
                        return try await generateWithAIHorde(prompt: prompt, session: activeSession)
                    } catch let fallbackError {
                        throw AppIconGeneratorError.serviceError("Nano Banana failed (\(nanoBananaError.localizedDescription)), Pollinations failed (\(pollinationsError.localizedDescription)) and the free AI Horde fallback also failed (\(fallbackError.localizedDescription)).")
                    }
                }
            }
        }
        do {
            return try await generateWithPollinations(prompt: prompt, seed: iconSeed, session: activeSession, apiKey: resolvedKey.isEmpty ? "" : resolvedKey, onProgress: onProgress)
        } catch let primaryError {
            do {
                onProgress?("Free image service unavailable — trying the anonymous AI Horde fallback…")
                return try await generateWithAIHorde(prompt: prompt, session: activeSession)
            } catch let fallbackError {
                throw AppIconGeneratorError.serviceError("Pollinations failed (\(primaryError.localizedDescription)) and the free AI Horde fallback also failed (\(fallbackError.localizedDescription)).")
            }
        }
    }

    private static func makeSession(_ session: URLSession?) throws -> URLSession {
        if let session { return session }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        configuration.timeoutIntervalForResource = 240
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }

    private static func generateWithPollinations(
        prompt: String,
        seed iconSeed: UInt64,
        session: URLSession,
        apiKey: String,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws -> GeneratedAppIcon {
        let usingKey = !apiKey.isEmpty
        let url = usingKey
            ? try authenticatedRequestURL(for: prompt, seed: iconSeed, model: "flux")
            : try requestURL(for: prompt, seed: iconSeed, model: "sana")
        let providerName = usingKey ? pollinationsFluxProviderName : pollinationsProviderName
        var lastError: Error = AppIconGeneratorError.serviceError("no response")
        for attempt in 0..<2 {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 120
            request.setValue("image/png,image/jpeg,image/*;q=0.8", forHTTPHeaderField: "Accept")
            if usingKey {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    lastError = AppIconGeneratorError.invalidImage("the service returned a non-HTTP response")
                    continue
                }
                guard (200..<300).contains(http.statusCode) else {
                    let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
                    let bodySnippet = (contentType.contains("json") || contentType.contains("text")) ? String(decoding: data.prefix(240), as: UTF8.self) : ""
                    let retryAfter = max(0, Int(http.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 0)
                    if http.statusCode == 402 || http.statusCode == 429 || (500..<600).contains(http.statusCode) {
                        if usingKey {
                            lastError = AppIconGeneratorError.serviceError("the Pollinations API key was rejected or rate-limited (HTTP \(http.statusCode))\(bodySnippet.isEmpty ? "" : " — \(bodySnippet)"). Check the Pollinations key in Settings → AI.")
                        } else if retryAfter > 0 && retryAfter <= 50 {
                            lastError = AppIconGeneratorError.serviceError("the free keyless image limit was reached (HTTP \(http.statusCode), retry after \(retryAfter)s). Add a Pollinations API key in Settings → AI to use Flux immediately.")
                        } else {
                            lastError = AppIconGeneratorError.serviceError("the free keyless image limit was reached (HTTP \(http.statusCode)). Wait 45 seconds and try again, or add a Pollinations API key in Settings → AI to use Flux immediately.")
                        }
                        if attempt == 0 && !usingKey {
                            let wait = retryAfter > 0 && retryAfter <= 50 ? retryAfter : (http.statusCode == 402 || http.statusCode == 429 ? 45 : 10)
                            onProgress?("Pollinations free limit reached — waiting \(wait)s before one automatic retry…")
                            try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000)
                            continue
                        }
                        if http.statusCode == 503 && attempt == 0 && usingKey {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            continue
                        }
                        break
                    }
                    lastError = AppIconGeneratorError.serviceError("HTTP \(http.statusCode)\(bodySnippet.isEmpty ? "" : " — \(bodySnippet)")")
                    break
                }
                guard data.count > 100 else {
                    lastError = AppIconGeneratorError.invalidImage("the image response was too small")
                    if attempt == 0 { try? await Task.sleep(nanoseconds: 1_000_000_000); continue }
                    break
                }
                let png = try normalizeIcon(data)
                return GeneratedAppIcon(pngData: png, prompt: prompt, generatorURL: url, provider: providerName)
            } catch let error as AppIconGeneratorError {
                lastError = error
                break
            } catch {
                lastError = AppIconGeneratorError.serviceError(error.localizedDescription)
                if attempt == 0 { try? await Task.sleep(nanoseconds: 1_500_000_000); continue }
            }
        }
        throw lastError
    }

    /// Nano Banana (Google's Gemini image model) via the Gemini API free tier.
    /// Tries the model ids in `geminiImageModels` in order so a retired id
    /// falls through to its successor; any other failure (bad key, quota
    /// exhausted, network) propagates so `generate` can fall back to the free
    /// Pollinations service.
    private static func generateWithNanoBanana(
        prompt: String,
        apiKey: String,
        session: URLSession
    ) async throws -> GeneratedAppIcon {
        let geminiBase = URL(string: "https://generativelanguage.googleapis.com")!
        var lastError: Error = AppIconGeneratorError.serviceError("no response")
        for model in geminiImageModels {
            let request = try geminiImageRequest(model: model, prompt: prompt, apiKey: apiKey)
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    lastError = AppIconGeneratorError.invalidImage("the service returned a non-HTTP response")
                    continue
                }
                if http.statusCode == 400 || http.statusCode == 404 {
                    // Model retired or unavailable for this key — try the next id.
                    lastError = AppIconGeneratorError.serviceError("Gemini model \(model) is unavailable (HTTP \(http.statusCode))")
                    continue
                }
                guard (200..<300).contains(http.statusCode) else {
                    let snippet = String(decoding: data.prefix(240), as: UTF8.self)
                    var hint = ""
                    if http.statusCode == 429 { hint = " — the free Nano Banana quota may be exhausted for now; the icon will fall back to Pollinations." }
                    if http.statusCode == 401 || http.statusCode == 403 { hint = " — the Google Gemini key in Settings → AI was rejected; create a fresh free key at aistudio.google.com." }
                    throw AppIconGeneratorError.serviceError("Gemini returned HTTP \(http.statusCode)\(snippet.isEmpty ? "" : " — \(snippet)")\(hint)")
                }
                guard let image = parseGeminiImageResponse(data), image.count > 100 else {
                    throw AppIconGeneratorError.invalidImage("Gemini returned no image (text-only response)")
                }
                let png = try normalizeIcon(image)
                return GeneratedAppIcon(pngData: png, prompt: prompt, generatorURL: request.url ?? geminiBase, provider: nanoBananaProviderName)
            } catch let error as AppIconGeneratorError {
                lastError = error
                break
            } catch {
                lastError = AppIconGeneratorError.serviceError(error.localizedDescription)
                break
            }
        }
        throw lastError
    }

    /// Anonymous, keyless fallback using AI Horde's free community workers.
    /// Submits an image job, polls until it finishes and downloads the result.
    private static func generateWithAIHorde(prompt: String, session: URLSession) async throws -> GeneratedAppIcon {
        struct SubmitResponse: Decodable { let id: String }
        struct CheckResponse: Decodable {
            let done: Bool?
            let faulted: Bool?
            let isPossible: Bool?
            enum CodingKeys: String, CodingKey {
                case done, faulted
                case isPossible = "is_possible"
            }
        }
        struct Generation: Decodable { let img: String }
        struct StatusResponse: Decodable { let generations: [Generation]? }

        var submitRequest = URLRequest(url: aiHordeSubmitURL)
        submitRequest.httpMethod = "POST"
        submitRequest.timeoutInterval = 60
        submitRequest.setValue(aiHordeAnonymousKey, forHTTPHeaderField: "apikey")
        submitRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        submitRequest.setValue(aiHordeClientAgent, forHTTPHeaderField: "Client-Agent")
        let body = aiHordePayload(prompt: prompt)
        submitRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

        let submitData: Data
        let submitResponse: URLResponse
        do {
            (submitData, submitResponse) = try await session.data(for: submitRequest)
        } catch {
            throw AppIconGeneratorError.serviceError("AI Horde request failed: \(error.localizedDescription)")
        }
        guard let submitHTTP = submitResponse as? HTTPURLResponse, (200..<300).contains(submitHTTP.statusCode) else {
            let status = (submitResponse as? HTTPURLResponse)?.statusCode ?? 0
            let message = String(decoding: submitData.prefix(240), as: UTF8.self)
            throw AppIconGeneratorError.serviceError("AI Horde submit returned HTTP \(status)\(message.isEmpty ? "" : " — \(message)")")
        }
        guard let job = try? JSONDecoder().decode(SubmitResponse.self, from: submitData), !job.id.isEmpty else {
            throw AppIconGeneratorError.serviceError("AI Horde did not return a job id")
        }

        let encodedJobID = job.id.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? ""
        guard !encodedJobID.isEmpty,
              let checkURL = URL(string: "https://aihorde.net/api/v2/generate/check/\(encodedJobID)"),
              let statusURL = URL(string: "https://aihorde.net/api/v2/generate/status/\(encodedJobID)") else {
            throw AppIconGeneratorError.serviceError("AI Horde returned an invalid job id")
        }
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            var checkRequest = URLRequest(url: checkURL)
            checkRequest.httpMethod = "GET"
            checkRequest.timeoutInterval = 30
            checkRequest.setValue(aiHordeAnonymousKey, forHTTPHeaderField: "apikey")
            checkRequest.setValue(aiHordeClientAgent, forHTTPHeaderField: "Client-Agent")
            guard let (checkData, checkResponse) = try? await session.data(for: checkRequest),
                  let http = checkResponse as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let check = try? JSONDecoder().decode(CheckResponse.self, from: checkData) else { continue }
            if check.faulted == true || check.isPossible == false {
                throw AppIconGeneratorError.serviceError("AI Horde could not generate the image (job faulted or no workers available)")
            }
            if check.done == true { break }
        }

        var statusRequest = URLRequest(url: statusURL)
        statusRequest.httpMethod = "GET"
        statusRequest.timeoutInterval = 30
        statusRequest.setValue(aiHordeAnonymousKey, forHTTPHeaderField: "apikey")
        statusRequest.setValue(aiHordeClientAgent, forHTTPHeaderField: "Client-Agent")
        let statusData: Data
        do {
            let (data, response) = try await session.data(for: statusRequest)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw AppIconGeneratorError.serviceError("AI Horde status returned HTTP \(code)")
            }
            statusData = data
        } catch let error as AppIconGeneratorError {
            throw error
        } catch {
            throw AppIconGeneratorError.serviceError("AI Horde status request failed: \(error.localizedDescription)")
        }
        guard let status = try? JSONDecoder().decode(StatusResponse.self, from: statusData),
              let imageURLString = status.generations?.first?.img,
              let imageURL = URL(string: imageURLString), !imageURLString.isEmpty else {
            throw AppIconGeneratorError.serviceError("AI Horde did not return an image in time")
        }
        var imageRequest = URLRequest(url: imageURL)
        imageRequest.httpMethod = "GET"
        imageRequest.timeoutInterval = 120
        let imageData: Data
        do {
            (imageData, _) = try await session.data(for: imageRequest)
        } catch {
            throw AppIconGeneratorError.serviceError("AI Horde image download failed: \(error.localizedDescription)")
        }
        guard imageData.count > 100 else {
            throw AppIconGeneratorError.invalidImage("the AI Horde image response was too small")
        }
        let png = try normalizeIcon(imageData)
        return GeneratedAppIcon(pngData: png, prompt: prompt, generatorURL: imageURL, provider: aiHordeProviderName)
    }

    /// Normalizes a user-uploaded icon image for iOS 26+: any input image is
    /// center-cropped to 1024×1024, alpha is removed (transparent pixels become
    /// white), rendered in sRGB and encoded as an opaque PNG. Does not run the
    /// Pollinations corner cleanup used for generated images. Dark and Tinted
    /// appearances are derived later by `writeIconSet`/`appearanceSet`.
    static func normalizeUploadedIcon(_ data: Data) throws -> Data {
        try normalizeIcon(data, cleanFreeServiceCorner: false)
    }

    /// Returns a valid 1024×1024 opaque PNG for an existing project icon:
    /// already-compliant artwork is returned unchanged, anything else is
    /// center-cropped, flattened onto white and resized to Apple's icon rules.
    static func usableIconPNG(from data: Data) throws -> Data {
        if isUsableIconPNG(data) { return data }
        return try normalizeUploadedIcon(data)
    }

    /// Finds the existing app icon in an `AppIcon.appiconset` regardless of
    /// its filename. Prefers images referenced by `Contents.json` (largest
    /// pixel area, light before dark/tinted) and falls back to the largest
    /// image file in the folder. This is how pulled repositories that still
    /// use `AppIcon.png` or legacy multi-size icon sets keep their icon.
    static func existingAppIconFile(in iconSet: URL, fileManager fm: FileManager = .default) -> URL? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: iconSet.path, isDirectory: &isDir), isDir.boolValue else { return nil }
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tif", "tiff"]
        var referenced: [URL] = []
        if let data = try? Data(contentsOf: iconSet.appendingPathComponent("Contents.json")),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let images = object["images"] as? [[String: Any]] {
            for image in images {
                guard let filename = image["filename"] as? String, !filename.isEmpty else { continue }
                let candidate = iconSet.appendingPathComponent(filename)
                if fm.fileExists(atPath: candidate.path) { referenced.append(candidate) }
            }
        }
        let direct = iconSet.appendingPathComponent(iconFileName)
        if fm.fileExists(atPath: direct.path) { referenced.append(direct) }
        let entries = (try? fm.contentsOfDirectory(at: iconSet, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        let onDisk = entries.filter { imageExtensions.contains($0.pathExtension.lowercased()) }
        referenced.append(contentsOf: onDisk)
        // De-duplicate in preference order while keeping light artwork ahead of variants.
        var seen = Set<String>()
        let candidates = referenced.filter { url in
            let path = url.standardizedFileURL.path
            return seen.insert(path).inserted
        }
        let sorted = candidates.compactMap { url -> (URL, Int)? in
            guard let area = imagePixelArea(of: url) else { return nil }
            return (url, area)
        }.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
            let lIsVariant = lhs.0.lastPathComponent.lowercased().contains("dark") || lhs.0.lastPathComponent.lowercased().contains("tinted")
            let rIsVariant = rhs.0.lastPathComponent.lowercased().contains("dark") || rhs.0.lastPathComponent.lowercased().contains("tinted")
            if lIsVariant != rIsVariant { return !lIsVariant }
            return lhs.0.path.count < rhs.0.path.count
        }
        return sorted.first?.0
    }

    private static func imagePixelArea(of url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              width.intValue > 0, height.intValue > 0 else { return nil }
        guard CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else { return nil }
        return width.intValue * height.intValue
    }

    /// True only for a decodable 1024×1024 PNG without an alpha channel — the
    /// only artwork that may be written into an iOS AppIcon.appiconset.
    static func isUsableIconPNG(_ data: Data) -> Bool {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == outputSize,
              image.height == outputSize else { return false }
        switch image.alphaInfo {
        case .none, .noneSkipLast, .noneSkipFirst:
            return true
        default:
            return false
        }
    }

    /// Crops/fits any input image into a 1024×1024 square, strips the alpha
    /// channel (transparent pixels become white), renders in sRGB and encodes
    /// an opaque PNG suitable for an iOS AppIcon.appiconset.
    static func normalizeIcon(_ data: Data, cleanFreeServiceCorner: Bool = true) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw AppIconGeneratorError.invalidImage("unsupported image data")
        }
        guard let sourceImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw AppIconGeneratorError.invalidImage("could not decode the image")
        }
        let width = outputSize
        let height = outputSize
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw AppIconGeneratorError.processingFailed("could not create the sRGB bitmap context")
        }
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1]) ?? CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        // Aspect-fill and center-crop so the icon is full-bleed without stretching.
        let srcW = CGFloat(sourceImage.width)
        let srcH = CGFloat(sourceImage.height)
        let scale = max(CGFloat(width) / srcW, CGFloat(height) / srcH)
        let drawW = srcW * scale
        let drawH = srcH * scale
        let rect = CGRect(x: (CGFloat(width) - drawW) / 2, y: (CGFloat(height) - drawH) / 2, width: drawW, height: drawH)
        context.draw(sourceImage, in: rect)
        if cleanFreeServiceCorner {
            cleanPollinationsCorner(in: context, width: width, height: height)
        }
        guard let outputImage = context.makeImage() else {
            throw AppIconGeneratorError.processingFailed("could not render the normalized icon")
        }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
            throw AppIconGeneratorError.processingFailed("could not create the PNG encoder")
        }
        CGImageDestinationAddImage(destination, outputImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw AppIconGeneratorError.processingFailed("could not encode the icon PNG")
        }
        return mutable as Data
    }

    /// The free Pollinations Classic endpoint burns a small wordmark into the
    /// bottom-right corner of every image (`nologo` was removed from that
    /// service in 2026). iOS app icons must not contain watermarks, so during
    /// normalization that corner is replaced with a feathered, mirrored patch
    /// of the artwork immediately above it and lightly blurred. Prompts ask
    /// for a centered symbol with a safe margin, so the corner is background.
    private static func cleanPollinationsCorner(in context: CGContext, width: Int, height: Int) {
        guard let data = context.data else { return }
        let bytesPerRow = context.bytesPerRow
        let bytesPerPixel = 4
        let rectX = Int((Double(width) * 0.738).rounded(.down))
        let rectW = width - rectX
        let rectY = Int((Double(height) * 0.894).rounded(.down))
        let rectH = height - rectY
        guard rectW > 0, rectH > 0, rectY - rectH >= 0 else { return }
        let feather = max(6, Int((Double(height) * 0.012).rounded()))
        let ptr = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        let srcStartY = rectY - rectH
        var blended = [Double](repeating: 0, count: rectW * rectH * 3)

        // 1. Mirror the artwork just above the corner rectangle into it, with a
        // soft top/left feather so there is no hard seam.
        for yy in 0..<rectH {
            let dstRow = (rectY + yy) * bytesPerRow
            let srcRow = (srcStartY + (rectH - 1 - yy)) * bytesPerRow
            let topFade = yy < feather ? Double(yy) / Double(feather) : 1
            for xx in 0..<rectW {
                let leftFade = xx < feather ? Double(xx) / Double(feather) : 1
                let alpha = topFade * leftFade
                let dstX = rectX + xx
                let dOff = dstRow + dstX * bytesPerPixel
                let sOff = srcRow + dstX * bytesPerPixel
                let index = (yy * rectW + xx) * 3
                for c in 0..<3 {
                    let original = Double(ptr[dOff + c])
                    let mirrored = Double(ptr[sOff + c])
                    blended[index + c] = original * (1 - alpha) + mirrored * alpha
                }
            }
        }

        // 2. Light 3×3 box blur inside the reconstructed corner.
        var blurred = blended
        for yy in 0..<rectH {
            for xx in 0..<rectW {
                let index = (yy * rectW + xx) * 3
                for c in 0..<3 {
                    var total = 0.0
                    for dy in -1...1 {
                        let sy = max(0, min(rectH - 1, yy + dy))
                        for dx in -1...1 {
                            let sx = max(0, min(rectW - 1, xx + dx))
                            total += blended[(sy * rectW + sx) * 3 + c]
                        }
                    }
                    blurred[index + c] = total / 9.0
                }
            }
        }

        // 3. Write back through the feather mask so the untouched edge matches
        // the surrounding artwork.
        for yy in 0..<rectH {
            let dstRow = (rectY + yy) * bytesPerRow
            let topFade = yy < feather ? Double(yy) / Double(feather) : 1
            for xx in 0..<rectW {
                let leftFade = xx < feather ? Double(xx) / Double(feather) : 1
                let alpha = topFade * leftFade
                guard alpha > 0 else { continue }
                let dstX = rectX + xx
                let dOff = dstRow + dstX * bytesPerPixel
                let index = (yy * rectW + xx) * 3
                for c in 0..<3 {
                    let original = Double(ptr[dOff + c])
                    let rebuilt = blurred[index + c]
                    let value = original * (1 - alpha) + rebuilt * alpha
                    ptr[dOff + c] = UInt8(max(0, min(255, Int(value.rounded()))))
                }
            }
        }
    }

    /// Asset-catalog Contents.json for an iOS 18+/26 single-size 1024 app icon
    /// with Light (default), Dark and Tinted (color) appearance variants.
    static func appIconSetContentsJSON(fileName: String = AppIconGenerator.iconFileName) -> String {
        """
        {
          "images" : [
            {
              "filename" : "\(fileName)",
              "idiom" : "universal",
              "platform" : "ios",
              "size" : "1024x1024"
            },
            {
              "appearances" : [
                {
                  "appearance" : "luminosity",
                  "value" : "dark"
                }
              ],
              "filename" : "\(darkIconFileName)",
              "idiom" : "universal",
              "platform" : "ios",
              "size" : "1024x1024"
            },
            {
              "appearances" : [
                {
                  "appearance" : "luminosity",
                  "value" : "tinted"
                }
              ],
              "filename" : "\(tintedIconFileName)",
              "idiom" : "universal",
              "platform" : "ios",
              "size" : "1024x1024"
            }
          ],
          "info" : {
            "author" : "xcode",
            "version" : 1
          }
        }

        """
    }
}

/// Light, Dark and Tinted (color) iOS 26 app-icon variants. The Light PNG is
/// the opaque App Store icon; the Dark and Tinted PNGs follow Apple's rules:
/// dark foreground artwork on a transparent background (the system supplies
/// the dark glass background) and a high-contrast grayscale luminance mask for
/// the system tint/color appearance.
struct AppIconAppearanceSet {
    let light: Data
    let dark: Data
    let tinted: Data
}

extension AppIconGenerator {
    static let darkIconFileName = "AppIcon-1024-dark.png"
    static let tintedIconFileName = "AppIcon-1024-tinted.png"

    /// Derives the Dark and Tinted variants from an opaque 1024×1024 Light
    /// icon. Smooth border backgrounds are removed with a contiguous
    /// edge-aware flood fill so Dark/Tinted have transparent backgrounds; for
    /// busy full-bleed backgrounds that cannot be keyed cleanly the variants
    /// remain opaque instead of producing holes in the artwork.
    static func appearanceSet(for lightPNG: Data) throws -> AppIconAppearanceSet {
        guard isUsableIconPNG(lightPNG) else {
            throw AppIconGeneratorError.invalidImage("an app icon must be a 1024×1024 opaque PNG")
        }
        let source = try rgbaPixels(from: lightPNG)
        let width = outputSize
        let height = outputSize
        let count = width * height
        let background = backgroundMask(pixels: source, width: width, height: height)
        let keyed = background.contains(true)
        let alpha = keyed ? smoothedAlpha(from: background, width: width, height: height) : [UInt8](repeating: 255, count: count)

        var dark = [UInt8](repeating: 0, count: count * 4)
        var tinted = [UInt8](repeating: 0, count: count * 4)
        for index in 0..<count {
            let offset = index * 4
            let a = alpha[index]
            if a == 0 { continue }
            let r = Double(source[offset]) / 255.0
            let g = Double(source[offset + 1]) / 255.0
            let b = Double(source[offset + 2]) / 255.0
            let af = Double(a) / 255.0

            // Dark: preserve the palette but subdue it for the dark glass
            // appearance; the transparent pixels show the system dark backdrop.
            let dr = pow(r, 1.06) * 0.86
            let dg = pow(g, 1.06) * 0.86
            let db = pow(b, 1.06) * 0.90
            dark[offset] = UInt8(max(0, min(255, (dr * af * 255.0).rounded())))
            dark[offset + 1] = UInt8(max(0, min(255, (dg * af * 255.0).rounded())))
            dark[offset + 2] = UInt8(max(0, min(255, (db * af * 255.0).rounded())))
            dark[offset + 3] = a

            // Tinted: grayscale luminance mask with strong light/dark shapes
            // (the system applies the user's color/tint to this appearance).
            let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
            let shaped = smoothStep(0.08, 0.92, luminance)
            let value = 0.16 + 0.82 * shaped
            let v = UInt8(max(0, min(255, (value * af * 255.0).rounded())))
            tinted[offset] = v
            tinted[offset + 1] = v
            tinted[offset + 2] = v
            tinted[offset + 3] = a
        }
        let darkPNG = try encodePNG(pixels: dark, width: width, height: height)
        let tintedPNG = try encodePNG(pixels: tinted, width: width, height: height)
        return AppIconAppearanceSet(light: lightPNG, dark: darkPNG, tinted: tintedPNG)
    }

    /// True for a decodable 1024×1024 PNG (alpha allowed) suitable for a Dark
    /// or Tinted icon appearance slot.
    static func isUsableAppearanceVariantPNG(_ data: Data) -> Bool {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == outputSize,
              image.height == outputSize else { return false }
        return true
    }

    /// Converts an icon PNG into an RGBA PNG, which Tauri's build requires for
    /// its bundled app icon. The app's own iOS icon is opaque (iOS 26 rules),
    /// so the alpha channel is added here. Returns nil when the source cannot
    /// be decoded.
    static func rgbaPNG(from data: Data) -> Data? {
        guard !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let rgba = context.makeImage() else { return nil }
        var output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, rgba, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// Writes AppIcon-1024.png plus its Dark and Tinted variants and the
    /// Contents.json declaring all three appearances. Returns changed names.
    @discardableResult
    static func writeIconSet(lightPNG: Data, to iconSet: URL, fileManager fm: FileManager = .default) throws -> [String] {
        let set = try appearanceSet(for: lightPNG)
        try fm.createDirectory(at: iconSet, withIntermediateDirectories: true)
        var changed: [String] = []
        func write(_ name: String, _ data: Data) throws {
            let url = iconSet.appendingPathComponent(name)
            if (try? Data(contentsOf: url)) != data {
                try data.write(to: url, options: .atomic)
                changed.append(name)
            }
        }
        try write(iconFileName, set.light)
        try write(darkIconFileName, set.dark)
        try write(tintedIconFileName, set.tinted)
        let contents = appIconSetContentsJSON()
        let contentsURL = iconSet.appendingPathComponent("Contents.json")
        if (try? String(contentsOf: contentsURL, encoding: .utf8)) != contents {
            try contents.write(to: contentsURL, atomically: true, encoding: .utf8)
            changed.append("Contents.json")
        }
        return changed
    }

    /// Adds missing Dark/Tinted appearance variants and updates Contents.json
    /// for an existing AppIcon set while preserving valid custom variants.
    @discardableResult
    static func ensureIconSetAppearances(in iconSet: URL) throws -> Bool {
        let lightURL = iconSet.appendingPathComponent(iconFileName)
        guard let light = try? Data(contentsOf: lightURL), isUsableIconPNG(light) else { return false }
        var changed = false
        var derived: AppIconAppearanceSet?
        func ensured(_ name: String, _ variant: (AppIconAppearanceSet) -> Data) throws {
            let url = iconSet.appendingPathComponent(name)
            if let existing = try? Data(contentsOf: url), isUsableAppearanceVariantPNG(existing) { return }
            let set: AppIconAppearanceSet
            if let derived { set = derived } else {
                let created = try appearanceSet(for: light)
                derived = created
                set = created
            }
            try variant(set).write(to: url, options: .atomic)
            changed = true
        }
        try ensured(darkIconFileName) { $0.dark }
        try ensured(tintedIconFileName) { $0.tinted }
        let contents = appIconSetContentsJSON()
        let contentsURL = iconSet.appendingPathComponent("Contents.json")
        if (try? String(contentsOf: contentsURL, encoding: .utf8)) != contents {
            try contents.write(to: contentsURL, atomically: true, encoding: .utf8)
            changed = true
        }
        return changed
    }

    // MARK: - Appearance rendering helpers

    private static func rgbaPixels(from data: Data) throws -> [UInt8] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw AppIconGeneratorError.invalidImage("could not decode the icon image")
        }
        let width = outputSize
        let height = outputSize
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ), let raw = context.data else {
            throw AppIconGeneratorError.processingFailed("could not create the appearance bitmap context")
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pointer = raw.assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: pointer, count: width * height * 4))
    }

    private static func encodePNG(pixels: [UInt8], width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bytesPerRow = width * 4
        var working = pixels
        guard let context = working.withUnsafeMutableBytes({ buffer -> CGContext? in
            CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )
        }), let outputImage = context.makeImage() else {
            throw AppIconGeneratorError.processingFailed("could not render the appearance variant")
        }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, UTType.png.identifier as CFString, 1, nil) else {
            throw AppIconGeneratorError.processingFailed("could not create the variant PNG encoder")
        }
        CGImageDestinationAddImage(destination, outputImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw AppIconGeneratorError.processingFailed("could not encode the variant PNG")
        }
        return mutable as Data
    }

    /// Contiguous edge-aware background detection: seeds from border pixels
    /// close to the border median color and grows through smoothly varying
    /// pixels, stopping at the sharp edge of the foreground artwork.
    private static func backgroundMask(pixels: [UInt8], width: Int, height: Int) -> [Bool] {
        let count = width * height
        var border: [(Double, Double, Double)] = []
        let step = 8
        var x = 0
        while x < width {
            for y in [0, height - 1] {
                let o = (y * width + x) * 4
                border.append((Double(pixels[o]) / 255.0, Double(pixels[o + 1]) / 255.0, Double(pixels[o + 2]) / 255.0))
            }
            x += step
        }
        var y = 0
        while y < height {
            for xx in [0, width - 1] {
                let o = (y * width + xx) * 4
                border.append((Double(pixels[o]) / 255.0, Double(pixels[o + 1]) / 255.0, Double(pixels[o + 2]) / 255.0))
            }
            y += step
        }
        guard !border.isEmpty else { return [Bool](repeating: false, count: count) }
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            return sorted[sorted.count / 2]
        }
        let medianR = median(border.map { $0.0 })
        let medianG = median(border.map { $0.1 })
        let medianB = median(border.map { $0.2 })
        func norm2(_ r: Double, _ g: Double, _ b: Double, _ rr: Double, _ gg: Double, _ bb: Double) -> Double {
            let dr = r - rr, dg = g - gg, db = b - bb
            return dr * dr + dg * dg + db * db
        }
        let seedDistance = 0.62 * 0.62
        let growthDistance = 0.105 * 0.105
        let maxDistance = 0.85 * 0.85
        var isBackground = [Bool](repeating: false, count: count)
        var queue: [Int] = []
        queue.reserveCapacity(count / 2)
        func consider(_ index: Int) {
            guard !isBackground[index] else { return }
            let o = index * 4
            let r = Double(pixels[o]) / 255.0
            let g = Double(pixels[o + 1]) / 255.0
            let b = Double(pixels[o + 2]) / 255.0
            let dist = norm2(r, g, b, medianR, medianG, medianB)
            guard dist <= maxDistance else { return }
            isBackground[index] = true
            queue.append(index)
        }
        // Seed along the border where the color is close to the border median.
        for bx in stride(from: 0, to: width, by: 2) {
            for by in [0, height - 1] {
                let index = by * width + bx
                let o = index * 4
                let r = Double(pixels[o]) / 255.0
                let g = Double(pixels[o + 1]) / 255.0
                let b = Double(pixels[o + 2]) / 255.0
                if norm2(r, g, b, medianR, medianG, medianB) <= seedDistance { consider(index) }
            }
        }
        for by in stride(from: 0, to: height, by: 2) {
            for bx in [0, width - 1] {
                let index = by * width + bx
                let o = index * 4
                let r = Double(pixels[o]) / 255.0
                let g = Double(pixels[o + 1]) / 255.0
                let b = Double(pixels[o + 2]) / 255.0
                if norm2(r, g, b, medianR, medianG, medianB) <= seedDistance { consider(index) }
            }
        }
        var head = 0
        while head < queue.count {
            let index = queue[head]
            head += 1
            let px = index % width
            let py = index / width
            let o = index * 4
            let cr = Double(pixels[o]) / 255.0
            let cg = Double(pixels[o + 1]) / 255.0
            let cb = Double(pixels[o + 2]) / 255.0
            let neighbors = [
                px > 0 ? index - 1 : -1,
                px < width - 1 ? index + 1 : -1,
                py > 0 ? index - width : -1,
                py < height - 1 ? index + width : -1,
            ]
            for neighbor in neighbors where neighbor >= 0 && !isBackground[neighbor] {
                let no = neighbor * 4
                let nr = Double(pixels[no]) / 255.0
                let ng = Double(pixels[no + 1]) / 255.0
                let nb = Double(pixels[no + 2]) / 255.0
                guard norm2(nr, ng, nb, cr, cg, cb) <= growthDistance else { continue }
                guard norm2(nr, ng, nb, medianR, medianG, medianB) <= maxDistance else { continue }
                isBackground[neighbor] = true
                queue.append(neighbor)
            }
        }
        let bgCount = queue.count
        let fraction = Double(bgCount) / Double(count)
        if fraction < 0.05 || fraction > 0.95 {
            return [Bool](repeating: false, count: count)
        }
        return isBackground
    }

    private static func smoothedAlpha(from background: [Bool], width: Int, height: Int) -> [UInt8] {
        let count = width * height
        var alpha = [UInt8](repeating: 0, count: count)
        for i in 0..<count { alpha[i] = background[i] ? 0 : 255 }
        var blurred = alpha
        for py in 0..<height {
            for px in 0..<width {
                let i = py * width + px
                if alpha[i] == 0 {
                    // Keep fully transparent background; only soften near edges.
                    let touchesForeground = (px > 0 && alpha[i - 1] > 0) || (px < width - 1 && alpha[i + 1] > 0)
                        || (py > 0 && alpha[i - width] > 0) || (py < height - 1 && alpha[i + width] > 0)
                    if !touchesForeground { continue }
                }
                var total = 0
                var samples = 0
                for dy in -1...1 {
                    let sy = py + dy
                    if sy < 0 || sy >= height { continue }
                    for dx in -1...1 {
                        let sx = px + dx
                        if sx < 0 || sx >= width { continue }
                        total += Int(alpha[sy * width + sx])
                        samples += 1
                    }
                }
                blurred[i] = UInt8(total / max(1, samples))
            }
        }
        // Do not let smoothing make the outside border non-transparent.
        for px in 0..<width {
            blurred[px] = 0
            blurred[(height - 1) * width + px] = 0
        }
        for py in 0..<height {
            blurred[py * width] = 0
            blurred[py * width + width - 1] = 0
        }
        return blurred
    }

    private static func smoothStep(_ edge0: Double, _ edge1: Double, _ value: Double) -> Double {
        guard edge1 > edge0 else { return value >= edge1 ? 1 : 0 }
        let t = max(0, min(1, (value - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}
