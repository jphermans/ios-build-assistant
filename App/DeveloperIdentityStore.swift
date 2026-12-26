import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

extension Notification.Name {
    static let developerIdentityChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.developerIdentityChanged")
}

enum DeveloperLogoError: LocalizedError {
    case unreadable
    case invalidImage
    case tooLarge(Int)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "The selected logo file could not be read."
        case .invalidImage:
            return "The selected file is not a valid PNG or JPG image."
        case .tooLarge(let bytes):
            return "The selected logo is too large (\(bytes) bytes; the limit is \(DeveloperIdentityStore.maxInputBytes) bytes)."
        }
    }
}

struct DeveloperIdentity: Equatable {
    static let logoAssetName = "DeveloperLogo"

    var name: String
    var logoPNG: Data?

    init(name: String, logoPNG: Data? = nil) {
        self.name = DeveloperIdentityStore.canonicalName(name)
        self.logoPNG = logoPNG
    }

    var hasName: Bool { !name.isEmpty }
    var hasLogo: Bool { logoPNG?.isEmpty == false }
    var isAvailable: Bool { hasName || hasLogo }
}

/// Persists the developer / studio name and logo chosen in App Settings.
///
/// The name is stored in the SQLite settings database (`app.developerName.v1`).
/// The logo is normalized to PNG (max 1024 px, transparency preserved) and stored
/// only as a BLOB in the same protected settings database (`app.developerLogo.png`).
/// A legacy Developer/DeveloperLogo.png file is imported and removed once.
/// Saved `.iosproject` drafts embed a snapshot of both values so a draft can be
/// restored on another Mac; loading a draft writes the logo back.
struct DeveloperIdentityStore {
    static let nameKey = "app.developerName.v1"
    static let logoDBKey = "app.developerLogo.png"
    static let includeInAboutKey = "app.developerIncludeInAbout.v1"
    static let logoFileName = "DeveloperLogo.png"
    static let developerDirectoryName = "Developer"
    static let defaultApplicationSupportFolder = "iOS Build Assistant"
    static let maxLogoDimension: CGFloat = 1024
    static let maxInputBytes = 12 * 1024 * 1024
    static let aboutScreenInstruction = "Create an About screen with this identity and logo."

    /// Canonicalizes the known brand spelling without touching arbitrary names:
    /// "JPH systems" / "JPH Systems" always becomes the correct "JPHsystems".
    static func canonicalName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.range(of: #"^JPH[ \t]+systems$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "JPHsystems"
        }
        return trimmed
    }

    /// Current saved identity (name and normalized logo PNG BLOB).
    func identity() -> DeveloperIdentity {
        DeveloperIdentity(name: loadName(), logoPNG: loadLogoPNG())
    }

    let rootDirectory: URL
    let defaults: UserDefaults

    init(rootDirectory: URL? = nil, defaults: UserDefaults = .standard) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory.standardizedFileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.rootDirectory = base.appendingPathComponent(Self.defaultApplicationSupportFolder, isDirectory: true)
        }
        self.defaults = defaults
    }

    var developerDirectory: URL {
        rootDirectory.appendingPathComponent(Self.developerDirectoryName, isDirectory: true)
    }

    var logoFileURL: URL {
        developerDirectory.appendingPathComponent(Self.logoFileName)
    }

    /// Whether new apps should include the saved developer name and logo on
    /// their About screen. Defaults to true to preserve existing behavior.
    func loadIncludeInAbout() -> Bool {
        SettingsDatabase.bool(forKey: Self.includeInAboutKey, default: true)
    }

    func saveIncludeInAbout(_ include: Bool) {
        SettingsDatabase.set(include, forKey: Self.includeInAboutKey)
        NotificationCenter.default.post(name: .developerIdentityChanged, object: nil)
    }

    func loadName() -> String {
        let raw = SettingsDatabase.string(forKey: Self.nameKey) ?? ""
        let canonical = Self.canonicalName(raw)
        if canonical != raw {
            SettingsDatabase.set(canonical, forKey: Self.nameKey)
        }
        return canonical
    }

    func loadLogoPNG() -> Data? {
        if let data = SettingsDatabase.data(forKey: Self.logoDBKey), !data.isEmpty {
            removeLegacyLogoFile()
            return data
        }
        // Import a legacy DeveloperLogo.png into the settings database once and
        // remove the old PNG so no setting files remain in Application Support.
        if let data = try? Data(contentsOf: logoFileURL), !data.isEmpty {
            if SettingsDatabase.set(data, forKey: Self.logoDBKey) {
                removeLegacyLogoFile()
            }
            return data
        }
        return nil
    }

    private func removeLegacyLogoFile() {
        let fm = FileManager.default
        if fm.fileExists(atPath: logoFileURL.path) {
            try? fm.removeItem(at: logoFileURL)
        }
        // Remove the now-empty Developer folder (ignore failures).
        if let contents = try? fm.contentsOfDirectory(atPath: developerDirectory.path), contents.isEmpty {
            try? fm.removeItem(at: developerDirectory)
        }
    }
    func saveName(_ name: String) {
        SettingsDatabase.set(Self.canonicalName(name), forKey: Self.nameKey)
        NotificationCenter.default.post(name: .developerIdentityChanged, object: nil)
    }

    /// Restores an identity snapshot from a saved/autosaved project draft.
    /// Empty or missing values never erase the current identity — the developer
    /// name and logo stay until they are explicitly changed or removed in App
    /// Settings. Returns true when something was restored.
    @discardableResult
    func restoreFromDraft(name: String?, logoPNG: Data?) -> Bool {
        var changed = false
        if let name {
            let trimmed = Self.canonicalName(name)
            if !trimmed.isEmpty, trimmed != loadName() {
                saveName(trimmed)
                changed = true
            }
        }
        if let logoPNG, !logoPNG.isEmpty {
            let current = loadLogoPNG()
            if current != logoPNG, (try? setLogo(data: logoPNG)) != nil {
                changed = true
            }
        }
        return changed
    }

    /// Validates, normalizes and stores logo bytes as PNG in Application Support.
    @discardableResult
    func setLogo(data: Data) throws -> Data {
        let png = try Self.normalizedLogoPNG(from: data)
        _ = SettingsDatabase.set(png, forKey: Self.logoDBKey)
        removeLegacyLogoFile()
        NotificationCenter.default.post(name: .developerIdentityChanged, object: nil)
        return png
    }

    @discardableResult
    func setLogo(from url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DeveloperLogoError.unreadable
        }
        return try setLogo(data: data)
    }

    func removeLogo() {
        SettingsDatabase.remove(forKey: Self.logoDBKey)
        removeLegacyLogoFile()
        NotificationCenter.default.post(name: .developerIdentityChanged, object: nil)
    }

    static func allowedLogoTypes() -> [UTType] {
        [.png, .jpeg]
    }

    /// Converts PNG/JPEG data into an opaque-or-transparent sRGB PNG no larger
    /// than 1024 px on its longest side. This keeps drafts and Application
    /// Support compact regardless of the source image.
    static func normalizedLogoPNG(from data: Data) throws -> Data {
        guard data.count <= maxInputBytes else { throw DeveloperLogoError.tooLarge(data.count) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source) as String?,
              let utType = UTType(type), utType.conforms(to: .image) else {
            throw DeveloperLogoError.invalidImage
        }
        // Only raster PNG or JPEG is supported (HEIC/SVG/PDF etc. are rejected).
        guard utType.conforms(to: .png) || utType.conforms(to: .jpeg) || utType.identifier == "public.jpeg" else {
            throw DeveloperLogoError.invalidImage
        }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width > 0, image.height > 0 else {
            throw DeveloperLogoError.invalidImage
        }
        let longest = CGFloat(max(image.width, image.height))
        let scale = min(1, maxLogoDimension / longest)
        let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw DeveloperLogoError.invalidImage
        }
        context.interpolationQuality = .high
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let composed = context.makeImage() else { throw DeveloperLogoError.invalidImage }
        let representation = NSBitmapImageRep(cgImage: composed)
        guard let png = representation.representation(using: .png, properties: [:]) else {
            throw DeveloperLogoError.invalidImage
        }
        return png
    }
}
