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
    static let pollinationsProviderName = "Pollinations (free, keyless)"
    static let aiHordeProviderName = "AI Horde (free fallback)"
    static let aiHordeSubmitURL = URL(string: "https://aihorde.net/api/v2/generate/async")!
    static let aiHordeAnonymousKey = "0000000000"
    static let aiHordeClientAgent = "iOSBuildAssistant:0.28.0:https://github.com/jphermans/ios-build-assistant"

    /// Builds a prompt that follows Apple's Icon Composer / iOS 26 guidance:
    /// a bold, centered, full-bleed symbol without baked-in text, borders or
    /// rounded corners, with simple shapes that read well at small sizes.
    static func iconPrompt(for description: String, appName: String) -> String {
        let cleaned = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        return "iOS 26 app icon for \(name.isEmpty ? "an iPhone app" : name): \(cleaned). Modern Apple app icon design, bold centered symbol, simple strong silhouette, full-bleed seamless square background, subtle Apple liquid-glass depth and soft highlights, high contrast, clean vector-like rendering, legible at small sizes, subject centered with generous safe margin, no text, no letters, no numbers, no words, no watermark, no border, no rounded corners, no iPhone mockup, square 1:1 composition"
    }

    static func requestURL(for prompt: String, seed: UInt64, model: String = "flux") throws -> URL {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#&=%+"))
        guard let encoded = prompt.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "\(endpoint)\(encoded)?width=1024&height=1024&seed=\(seed)&model=\(model)") else {
            throw AppIconGeneratorError.invalidPromptURL
        }
        return url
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
    /// PNG. Pollinations is tried first (free and keyless, no AI tokens); when it
    /// fails or is rate-limited, the anonymous AI Horde free image service is
    /// used as a fallback so no configured provider token is ever needed.
    static func generate(description: String, appName: String, seedOverride: UInt64? = nil, session: URLSession? = nil) async throws -> GeneratedAppIcon {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { throw AppIconGeneratorError.missingDescription }
        let prompt = iconPrompt(for: trimmed, appName: appName)
        let iconSeed = seedOverride ?? seed(for: appName + "|" + trimmed)
        let activeSession = try makeSession(session)
        do {
            return try await generateWithPollinations(prompt: prompt, seed: iconSeed, session: activeSession)
        } catch let primaryError {
            do {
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

    private static func generateWithPollinations(prompt: String, seed iconSeed: UInt64, session: URLSession) async throws -> GeneratedAppIcon {
        let url = try requestURL(for: prompt, seed: iconSeed)
        var lastError: Error = AppIconGeneratorError.serviceError("no response")
        for attempt in 0..<2 {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 120
            request.setValue("image/png,image/jpeg,image/*;q=0.8", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    lastError = AppIconGeneratorError.invalidImage("the service returned a non-HTTP response")
                    continue
                }
                guard (200..<300).contains(http.statusCode) else {
                    let contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
                    let snippet = contentType.contains("text") ? String(decoding: data.prefix(160), as: UTF8.self) : ""
                    lastError = AppIconGeneratorError.serviceError("HTTP \(http.statusCode)\(snippet.isEmpty ? "" : " — \(snippet)")")
                    if http.statusCode == 429 || (500..<600).contains(http.statusCode) {
                        if attempt == 0 { try? await Task.sleep(nanoseconds: 1_500_000_000); continue }
                    }
                    break
                }
                guard data.count > 100 else {
                    lastError = AppIconGeneratorError.invalidImage("the image response was too small")
                    if attempt == 0 { try? await Task.sleep(nanoseconds: 1_000_000_000); continue }
                    break
                }
                let png = try normalizeIcon(data)
                return GeneratedAppIcon(pngData: png, prompt: prompt, generatorURL: url, provider: pollinationsProviderName)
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
        let body: [String: Any] = [
            "prompt": prompt + " ### text, letters, words, watermark, signature, border, frame, rounded corners, blurry, low quality, deformed",
            "negative_prompt": "text, letters, words, watermark, signature, border, frame, rounded corners, blurry, low quality, deformed",
            "params": [
                "width": outputSize,
                "height": outputSize,
                "steps": 25,
                "cfg_scale": 7,
                "sampler_name": "k_euler",
                "karras": true
            ],
            "models": [
                "Flux.1-Schnell fp8 (Compact)",
                "AlbedoBase XL (SDXL)",
                "Dreamshaper",
                "stable_diffusion"
            ],
            "nsfw": false,
            "r2": true,
            "shared": false,
            "replacement_filter": true
        ]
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

    /// Asset-catalog Contents.json for an iOS 18+/26 single-size 1024 app icon.
    static func appIconSetContentsJSON(fileName: String = AppIconGenerator.iconFileName) -> String {
        """
        {
          "images" : [
            {
              "filename" : "\(fileName)",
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

    static func pixelDimensions(ofPNG data: Data) -> (width: Int, height: Int, hasAlpha: Bool)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let alpha = image.alphaInfo
        let hasAlpha: Bool
        switch alpha {
        case .none, .noneSkipFirst, .noneSkipLast: hasAlpha = false
        default: hasAlpha = true
        }
        return (image.width, image.height, hasAlpha)
    }
}
