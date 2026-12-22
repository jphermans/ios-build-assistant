import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum ReferenceImageError: LocalizedError {
    case empty
    case tooLarge(Int)
    case unreadable(String)
    case encodingFailed
    case invalidStoredImage(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "The reference image is empty."
        case .tooLarge(let bytes):
            return "The reference image is too large (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)); the limit is \(ByteCountFormatter.string(fromByteCount: Int64(ReferenceImageAttachment.maxInputBytes), countStyle: .file))). Choose a smaller screenshot or copy it first."
        case .unreadable(let detail):
            return "Could not read the reference image: \(detail). Use a PNG, JPEG, HEIC or WebP image."
        case .encodingFailed:
            return "Could not normalize the reference image for sending to the AI provider."
        case .invalidStoredImage(let detail):
            return "The saved reference image in this project file is invalid: \(detail)"
        }
    }
}

/// Normalized UI reference image attached to a New Project prompt. Stored as an
/// opaque PNG/JPEG with a longest edge of at most 1568 px so it stays fast and
/// within provider limits. Base64 data is only produced when building provider
/// request payloads and is never logged or written into `.iosproject` text.
struct ReferenceImageAttachment: Equatable {
    static let maxLongestEdge = 1568
    static let maxInputBytes = 30 * 1024 * 1024
    /// PNGs above this size are re-encoded as high-quality JPEG for transport.
    static let pngSizePreference = 3 * 1024 * 1024

    let data: Data
    let mediaType: String
    let pixelWidth: Int
    let pixelHeight: Int
    let originalName: String?

    var base64: String { data.base64EncodedString() }
    var dataURI: String { "data:\(mediaType);base64,\(base64)" }
    var mediaTypeLabel: String {
        switch mediaType {
        case "image/png": return "PNG"
        case "image/jpeg": return "JPEG"
        default: return mediaType
        }
    }
    var summary: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        let name = originalName.map { " · \($0)" } ?? ""
        return "\(pixelWidth)×\(pixelHeight) \(mediaTypeLabel) · \(size)\(name)"
    }

    /// Validates a previously normalized image restored from a `.iosproject` draft.
    init(storedData: Data, mediaType: String, originalName: String? = nil) throws {
        guard !storedData.isEmpty else { throw ReferenceImageError.empty }
        guard mediaType == "image/png" || mediaType == "image/jpeg" else {
            throw ReferenceImageError.invalidStoredImage("unsupported media type \(mediaType)")
        }
        guard let source = CGImageSourceCreateWithData(storedData as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            throw ReferenceImageError.invalidStoredImage("the image data could not be decoded")
        }
        self.data = storedData
        self.mediaType = mediaType
        self.pixelWidth = width
        self.pixelHeight = height
        self.originalName = originalName
    }

    /// Decodes PNG/JPEG/HEIC/WebP, applies EXIF orientation, scales the longest
    /// edge down to `maxLongestEdge`, flattens transparency onto white and
    /// encodes an opaque PNG (or JPEG when the PNG would be very large).
    static func normalized(from rawData: Data, originalName: String? = nil, maxLongestEdge: Int = ReferenceImageAttachment.maxLongestEdge) throws -> ReferenceImageAttachment {
        guard !rawData.isEmpty else { throw ReferenceImageError.empty }
        guard rawData.count <= maxInputBytes else { throw ReferenceImageError.tooLarge(rawData.count) }
        guard let source = CGImageSourceCreateWithData(rawData as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw ReferenceImageError.unreadable("the file is not a supported image")
        }
        let limit = max(64, maxLongestEdge)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        let decoded: CGImage?
        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            decoded = thumbnail
        } else {
            decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let cgImage = decoded, cgImage.width > 0, cgImage.height > 0 else {
            throw ReferenceImageError.unreadable("the image could not be decoded")
        }
        // Never upscale; if ImageIO returned something larger than the limit
        // (very large originals on unusual codecs), redraw at the clamped size.
        let longest = max(cgImage.width, cgImage.height)
        let scale = longest > limit ? CGFloat(limit) / CGFloat(longest) : 1
        let targetWidth = max(1, Int((CGFloat(cgImage.width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(cgImage.height) * scale).rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: targetWidth * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else {
            throw ReferenceImageError.encodingFailed
        }
        context.interpolationQuality = .high
        context.setFillColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 1]) ?? CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let flattened = context.makeImage() else { throw ReferenceImageError.encodingFailed }

        if let png = encode(flattened, type: .png, quality: nil), png.count <= pngSizePreference {
            return ReferenceImageAttachment(
                data: png,
                mediaType: "image/png",
                pixelWidth: targetWidth,
                pixelHeight: targetHeight,
                originalName: cleanName(originalName)
            )
        }
        if let jpeg = encode(flattened, type: .jpeg, quality: 0.9) {
            return ReferenceImageAttachment(
                data: jpeg,
                mediaType: "image/jpeg",
                pixelWidth: targetWidth,
                pixelHeight: targetHeight,
                originalName: cleanName(originalName)
            )
        }
        throw ReferenceImageError.encodingFailed
    }

    private init(data: Data, mediaType: String, pixelWidth: Int, pixelHeight: Int, originalName: String?) {
        self.data = data
        self.mediaType = mediaType
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.originalName = originalName
    }

    private static func cleanName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let last = (trimmed as NSString).lastPathComponent
        return String(last.prefix(120))
    }

    private static func encode(_ image: CGImage, type: UTType, quality: Double?) -> Data? {
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(mutable, type.identifier as CFString, 1, nil) else { return nil }
        var properties: [CFString: Any] = [:]
        if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, image, properties.isEmpty ? nil : properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutable as Data
    }

    // MARK: - Prompt integration

    /// Used when a reference image is attached but the prompt field is empty.
    static let fallbackPrompt = "Recreate the attached reference screenshot as a working SwiftUI app that matches its layout, colors, typography, components and navigation."

    /// Used when a screenshot is attached in Edit with AI and the change prompt is empty.
    static let adaptFallbackPrompt = "Review the attached screenshot of the current app and improve layout alignment, spacing, contrast, and visual polish while keeping all existing features."

    /// Resolves the effective prompt for Create New or Edit with AI. A typed
    /// prompt always wins; an attached image with an empty prompt receives the
    /// mode-appropriate default prompt; otherwise the prompt stays empty.
    static func resolvedPrompt(_ typed: String, referenceImage: ReferenceImageAttachment?, adapting: Bool) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        guard referenceImage != nil else { return "" }
        return adapting ? adaptFallbackPrompt : fallbackPrompt
    }

    static func agentImage(from attachment: ReferenceImageAttachment) -> AgentImage {
        AgentImage(
            mimeType: attachment.mediaType,
            base64: attachment.base64,
            pixelWidth: attachment.pixelWidth,
            pixelHeight: attachment.pixelHeight
        )
    }

    /// Builds the system/user text and multimodal image attachment for either
    /// Create New (`adapting: false`) or Edit with AI (`adapting: true`). Used
    /// by CodingAgent and directly testable for all provider payload formats.
    static func attachedMessages(system: String, user: String, referenceImage: ReferenceImageAttachment, adapting: Bool) -> (system: String, user: String, images: [AgentImage]) {
        let section = adapting ? adaptPromptSection : promptSection
        let note = adapting ? adaptUserPromptNote : userPromptNote
        return (
            system: system + section,
            user: user + note,
            images: [agentImage(from: referenceImage)]
        )
    }

    /// Short note appended to the user message when editing an existing app
    /// from its running screenshot.
    static let adaptUserPromptNote = "\n\nA screenshot of the current running app is attached to this message. Follow the CURRENT APP SCREENSHOT instructions in the system prompt, inspect the screenshot against the existing app, and apply the requested visual and layout changes while preserving existing functionality."

    /// Detailed instructions for Edit with AI: treat the screenshot as the
    /// current app state and make targeted visual/layout improvements without
    /// breaking existing screens, data, navigation or behavior.
    static let adaptPromptSection = """


    === CURRENT APP SCREENSHOT (VISUAL REFERENCE FOR EDITING) ===
    A screenshot of the current running app is attached to the user message. It shows the existing app; it is not a new design to recreate from scratch.
    Inspect it carefully together with the existing SwiftUI source files and change request:
    - Compare the screenshot with the current SwiftUI layout and views. Identify concrete visual issues the user asked about (alignment, spacing, hierarchy, truncation, crowding, contrast, dark/light mode readability, card density, typography, controls) and apply targeted SwiftUI fixes scoped to the files that need them.
    - Preserve all existing screens, navigation, models, persistence, data and interactive behavior. Never remove features, rename public types, or replace the app with a static mockup.
    - Use the existing design language, colors, spacing conventions and reusable components where possible, and keep adaptive layouts working for iPhone, iPhone Duo (compact and regular widths) and iPad. Do not hard-code one device size or embed the screenshot as an image asset.
    - Keep the existing app name, bundle identifier, tab structure, accessibility identifiers/labels and user-visible copy unless the user explicitly asked to change them. Update previews or sample data only when needed.
    - If the screenshot is combined with the user's typed change request, satisfy that request first; if the change request is the default review instruction, focus on layout alignment, spacing, contrast, dark-mode readability and visual polish.
    Return only the new or changed complete Swift files in the normal ===FILE=== format.
    """

    /// Short note appended to the user message that carries the image.
    static let userPromptNote = "\n\nA reference UI image is attached to this message. Follow the REFERENCE IMAGE instructions in the system prompt and build a working SwiftUI app that resembles the reference design."

    /// Detailed extraction instructions added to the system prompt. Works
    /// together with the existing REFERENCE BINARY ANALYSIS section when a
    /// reference app was also inspected.
    static let promptSection = """


    === REFERENCE IMAGE (VISUAL REFERENCE) ===
    A reference UI screenshot/mockup is attached to the user message — treat it as visual reference for an original implementation, never as an asset to embed.
    Analyze it carefully before writing code:
    - Inventory every visible screen and section: navigation bars, titles, tabs, search fields, segmented controls, cards, lists, grids, charts, forms, buttons, toolbars, floating actions, empty/loading states and sheets.
    - Work out the layout hierarchy and approximate spacing: margins, row heights, card corner radii, columns, alignment, hierarchy and safe areas. Rebuild it with flexible SwiftUI layouts that adapt to iPhone, iPhone Duo (compact outer and regular inner screens) and iPad using NavigationStack/NavigationSplitView, stacks, Grid/LazyVGrid and ViewThatFits — never hard-code one device size.
    - Extract the palette: background, surfaces, cards, accent, text primary/secondary, success/warning/destructive and any gradients. Support light and dark mode with accessible contrast; use gradients and materials where the reference uses them.
    - Match the typography hierarchy (large/title/headline/body/caption, monospaced numbers if shown) with semantic SwiftUI fonts and Dynamic Type, and match iconography with SF Symbols. Do not embed external images, logos or copyrighted assets; draw simple shapes/gradients/SF Symbols instead.
    - Implement the interactive behaviour implied by every control: taps, navigation, tabs, toggles, pickers, selection, search/filter, add/edit/delete and persistence (UserDefaults or SwiftData) with realistic sample data. Put models in Models/, reusable views in Components/, screens in Views/ and observable state in Store/.
    - If the user says "like this image/screenshot" or "make something similar", produce the closest faithful functional SwiftUI app: same visual design language, layout structure, color palette, component shapes and navigation flow, with complete working interactions rather than a static mockup. Do not add watermarks or copy unrelated branding.
    If a REFERENCE BINARY ANALYSIS section is also present, combine the binary's screens/features with this image's visual design so the generated app resembles both the reference app and the screenshot.
    """
}