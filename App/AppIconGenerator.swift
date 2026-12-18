import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct GeneratedAppIcon {
    let pngData: Data
    let prompt: String
    let generatorURL: URL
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
    static let endpoint = "https://image.pollinations.ai/prompt/"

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
              let url = URL(string: "\(endpoint)\(encoded)?width=1024&height=1024&seed=\(seed)&model=\(model)&nologo=true") else {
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
    /// PNG. Retries once on a transient service/network failure.
    static func generate(description: String, appName: String, session: URLSession? = nil) async throws -> GeneratedAppIcon {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { throw AppIconGeneratorError.missingDescription }
        let prompt = iconPrompt(for: trimmed, appName: appName)
        let url = try requestURL(for: prompt, seed: seed(for: appName + "|" + trimmed))

        let activeSession: URLSession
        if let session {
            activeSession = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 120
            configuration.timeoutIntervalForResource = 180
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            activeSession = URLSession(configuration: configuration)
        }

        var lastError: Error = AppIconGeneratorError.serviceError("no response")
        for attempt in 0..<2 {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 120
            request.setValue("image/png,image/jpeg,image/*;q=0.8", forHTTPHeaderField: "Accept")
            do {
                let (data, response) = try await activeSession.data(for: request)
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
                return GeneratedAppIcon(pngData: png, prompt: prompt, generatorURL: url)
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

    /// Crops/fits any input image into a 1024×1024 square, strips the alpha
    /// channel (transparent pixels become white), renders in sRGB and encodes
    /// an opaque PNG suitable for an iOS AppIcon.appiconset.
    static func normalizeIcon(_ data: Data) throws -> Data {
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
