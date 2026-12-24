import SwiftUI
import AppKit

/// Persistent custom artwork for the floating desktop Agent badge. The image is
/// normalized to a 256×256 PNG and stored as a BLOB in the protected SQLite
/// settings database (no extra files in Application Support). Replacing the
/// badge is done by dropping an image file onto the floating icon or through
/// its right-click menu; "Reset Agent Icon" restores the default sparkles badge.
@MainActor
final class FloatingAgentIconCustomization: ObservableObject {
    static let shared = FloatingAgentIconCustomization()
    static let customImageKey = "ui.floatingAgentIcon.customImage.v1"
    static let maxInputBytes = 8 * 1024 * 1024
    static let pixelSize = 256
    static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "webp", "bmp", "icns"]

    @Published private(set) var customPNG: Data?

    /// Current custom image, decoded once from the stored PNG.
    var customImage: NSImage? {
        guard let customPNG else { return nil }
        return NSImage(data: customPNG)
    }

    var hasCustomImage: Bool { customPNG != nil }

    private init() {
        if let stored = SettingsDatabase.data(forKey: Self.customImageKey), !stored.isEmpty {
            customPNG = stored
        }
    }

    /// Loads an image file chosen from Finder/Desktop or the open panel.
    func replace(withFileAt url: URL) throws {
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty && !Self.allowedExtensions.contains(ext) {
            throw FloatingAgentIconError.unsupportedType(url.lastPathComponent)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw FloatingAgentIconError.readFailed(error.localizedDescription)
        }
        try replace(withImageData: data)
    }

    /// Accepts raw image bytes (PNG/TIFF/JPEG/etc.), validates and normalizes
    /// them to the stored 256×256 PNG.
    func replace(withImageData data: Data) throws {
        guard !data.isEmpty else { throw FloatingAgentIconError.notImage }
        guard data.count <= Self.maxInputBytes else {
            throw FloatingAgentIconError.tooLarge(ByteCountFormatter.string(fromByteCount: Int64(Self.maxInputBytes), countStyle: .file))
        }
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else {
            throw FloatingAgentIconError.notImage
        }
        try replace(withImage: image)
    }

    func replace(withImage image: NSImage) throws {
        guard image.size.width > 0, image.size.height > 0 else { throw FloatingAgentIconError.notImage }
        let png = try Self.normalizedPNG(from: image)
        guard SettingsDatabase.set(png, forKey: Self.customImageKey) else {
            throw FloatingAgentIconError.saveFailed
        }
        customPNG = png
    }

    /// Accepts an image dropped from Finder, a browser or another app.
    @discardableResult
    func acceptDrop(from pasteboard: NSPasteboard) -> Bool {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first {
            do {
                try replace(withFileAt: url)
                return true
            } catch {
                NSSound.beep()
                return false
            }
        }
        if let data = pasteboard.data(forType: .png) ?? pasteboard.data(forType: .tiff) {
            do {
                try replace(withImageData: data)
                return true
            } catch {
                NSSound.beep()
                return false
            }
        }
        if let image = NSImage(pasteboard: pasteboard) {
            do {
                try replace(withImage: image)
                return true
            } catch {
                NSSound.beep()
                return false
            }
        }
        NSSound.beep()
        return false
    }

    func resetToDefault() {
        SettingsDatabase.remove(forKey: Self.customImageKey)
        customPNG = nil
    }

    /// Flattens onto an opaque square with aspect-fill cropping and exports a
    /// 256×256 PNG suitable for the circular badge.
    static func normalizedPNG(from image: NSImage) throws -> Data {
        let size = pixelSize
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: size,
            pixelsHigh: size,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw FloatingAgentIconError.notImage
        }
        rep.size = NSSize(width: size, height: size)
        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            NSGraphicsContext.restoreGraphicsState()
            throw FloatingAgentIconError.notImage
        }
        NSGraphicsContext.current = context
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        let sourceSize = image.size
        let scale = max(CGFloat(size) / sourceSize.width, CGFloat(size) / sourceSize.height)
        let drawWidth = sourceSize.width * scale
        let drawHeight = sourceSize.height * scale
        let rect = NSRect(x: (CGFloat(size) - drawWidth) / 2, y: (CGFloat(size) - drawHeight) / 2, width: drawWidth, height: drawHeight)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]), !png.isEmpty else {
            throw FloatingAgentIconError.notImage
        }
        return png
    }
}

enum FloatingAgentIconError: LocalizedError {
    case unsupportedType(String)
    case readFailed(String)
    case notImage
    case tooLarge(String)
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedType(let name):
            return "“\(name)” is not a supported image. Drop a PNG, JPEG, HEIC, TIFF, GIF or WebP image onto the floating Agent icon."
        case .readFailed(let detail):
            return "Could not read the dropped image: \(detail)"
        case .notImage:
            return "That file is not a readable image. Drop an image such as a PNG or JPEG onto the floating Agent icon."
        case .tooLarge(let limit):
            return "That image is larger than \(limit). Choose a smaller image for the floating Agent icon."
        case .saveFailed:
            return "Could not save the custom Agent icon in settings.sqlite3."
        }
    }
}
