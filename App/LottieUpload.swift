import Foundation

/// A user-uploaded Lottie animation attached to a New Project when the Lottie
/// SPM preset is selected. The file is stored in the `.iosproject` draft as
/// base64 data and written into `<App>/Resources/Lottie/` before XcodeGen, so
/// it is bundled and available to the coding agent. `.json` (Lottie JSON) and
/// `.lottie` (dotLottie ZIP archive) files are accepted.
struct LottieAnimationUpload: Codable, Equatable, Identifiable {
    static let maxFiles = 6
    static let maxFileBytes = 12 * 1024 * 1024
    static let resourceFolder = "Resources/Lottie"

    var id: String
    var resourceName: String
    var fileExtension: String
    var originalFileName: String
    var data: Data

    var fileName: String { "\(resourceName).\(fileExtension)" }
    var resourcePath: String { "\(Self.resourceFolder)/\(fileName)" }

    var summary: String {
        "\(fileName) (\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)))"
    }

    var isDotLottie: Bool { fileExtension == "lottie" }

    init(id: String = UUID().uuidString.lowercased(), resourceName: String, fileExtension: String, originalFileName: String, data: Data) {
        self.id = id
        self.resourceName = resourceName
        self.fileExtension = fileExtension
        self.originalFileName = originalFileName
        self.data = data
    }

    /// Validates an uploaded file before adding it to the project. Lottie JSON
    /// must be a JSON object containing a `layers` array; dotLottie files must
    /// be a ZIP archive (`PK` magic bytes).
    static func make(from url: URL, existing: [LottieAnimationUpload] = []) throws -> LottieAnimationUpload {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw LottieUploadError("Could not read \(url.lastPathComponent): \(error.localizedDescription)")
        }
        return try make(data: data, fileName: url.lastPathComponent, existing: existing)
    }

    static func make(data: Data, fileName: String, existing: [LottieAnimationUpload] = []) throws -> LottieAnimationUpload {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard ext == "json" || ext == "lottie" else {
            throw LottieUploadError("Choose a Lottie .json or .lottie file.")
        }
        guard !data.isEmpty else {
            throw LottieUploadError("\(fileName) is empty — choose a valid Lottie animation.")
        }
        guard data.count <= maxFileBytes else {
            throw LottieUploadError("\(fileName) is larger than \(ByteCountFormatter.string(fromByteCount: Int64(maxFileBytes), countStyle: .file)) — choose a smaller Lottie file.")
        }
        if existing.count >= maxFiles, !existing.contains(where: { $0.originalFileName.caseInsensitiveCompare(fileName) == .orderedSame }) {
            throw LottieUploadError("You can upload up to \(maxFiles) Lottie animations per project. Remove one before adding another.")
        }
        if ext == "json" {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  object["layers"] is [Any] else {
                throw LottieUploadError("\(fileName) is not a valid Lottie JSON animation (expected a JSON object with a layers array).")
            }
        } else {
            let magic: [UInt8] = [0x50, 0x4B]
            guard data.count >= 2, Array(data.prefix(2)) == magic else {
                throw LottieUploadError("\(fileName) is not a valid .lottie archive (expected a dotLottie ZIP file).")
            }
        }
        let base = sanitizedResourceName(from: (fileName as NSString).deletingPathExtension)
        var name = base
        var suffix = 2
        let used = Set(existing.filter { $0.originalFileName.caseInsensitiveCompare(fileName) != .orderedSame }.map { $0.resourceName.lowercased() })
        while used.contains(name.lowercased()) {
            name = "\(base)-\(suffix)"
            suffix += 1
        }
        return LottieAnimationUpload(resourceName: name, fileExtension: ext, originalFileName: fileName, data: data)
    }

    static func sanitizedResourceName(from raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .map { character -> Character in
                if character.isLetter || character.isNumber || character == "_" || character == "-" || character == " " { return character }
                return "-"
            }
        let collapsed = String(cleaned)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return collapsed.isEmpty ? "Animation" : collapsed
    }

    /// Writes the uploaded animation into `<Resources>/Lottie/` during project
    /// creation. Paths are derived from sanitized resource names only.
    @discardableResult
    func write(to resourcesFolder: URL) throws -> URL {
        let folder = resourcesFolder.appendingPathComponent("Lottie", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(fileName, isDirectory: false).standardizedFileURL
        let root = folder.standardizedFileURL.path + "/"
        guard target.path.hasPrefix(root) else {
            throw LottieUploadError("Unsafe Lottie file path: \(fileName)")
        }
        try data.write(to: target, options: .atomic)
        return target
    }

    /// Prompt section telling the coding agent which Lottie animations are
    /// already bundled and how to display them with the Lottie SwiftUI API.
    static func promptSection(selected: [LottieAnimationUpload]) -> String {
        guard !selected.isEmpty else { return "" }
        var lines: [String] = ["", "", "UPLOADED LOTTIE ANIMATIONS — ALREADY BUNDLED IN THE APP (read these instructions before editing the SwiftUI code):"]
        for file in selected {
            lines.append("- \(file.resourcePath) (resource name \"\(file.resourceName)\", \(file.isDotLottie ? "dotLottie archive" : "Lottie JSON"))")
        }
        lines.append("- The Lottie SPM package is already linked in project.yml; add `import Lottie` in the view that displays an animation.")
        lines.append("- For `.json` files use `LottieView(animation: LottieAnimation.named(\"<resource name>\"))` from the Lottie SwiftUI API with `.playing()`, `.looping()` (or the loop mode that fits), `.animationSpeed(...)`, `.resizable()` and a sensible `.frame(...)`. For `.lottie` dotLottie files use the package's dotLottie API (`DotLottieFile.named(\"<resource name>\")` with `LottieView(dotLottie:)`) when available in Lottie 4.5, falling back to `LottieAnimation.named(\"<resource name>\")`; handle a nil animation with a graceful placeholder.")
        lines.append("- Use at least one uploaded animation prominently where it fits the app (launch/splash, hero header, onboarding, empty state or celebration), keep a polished static fallback if the animation cannot load, and respect Reduce Motion when practical.")
        lines.append("- Whenever an uploaded Lottie file was updated, the latest version has been copied into the project folder at Resources/Lottie; update or keep the SwiftUI code that displays it so the app uses the latest animation file at the resource name above.")
        lines.append("- Never return the animation bytes, base64 or JSON body as a ===FILE block and never overwrite or delete these files; they are already in Resources/Lottie and copied into the app bundle.")
        return lines.joined(separator: "\n")
    }
}

struct LottieUploadError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
