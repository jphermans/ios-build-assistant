import Foundation

struct SwiftPackageDeclarationError: Error {
    let reason: String
}

/// A curated Swift Package Manager dependency written into `project.yml`
/// (`packages:` + the app target's `dependencies:` block) before XcodeGen runs.
/// Persisted in `.iosproject` drafts and the settings SQLite autosave, and sent
/// to the coding agent so generated apps can import the product module.
struct SwiftPackageDependency: Codable, Equatable, Hashable, Identifiable {
    var name: String
    var url: String
    var fromVersion: String
    var productName: String

    var id: String { "\(url.lowercased())|\(productName.lowercased())" }

    var packageLabel: String {
        "\(name) — \(url) (from \(fromVersion), product \(productName))"
    }

    var summary: String {
        switch name.lowercased() {
        case "markdown": return "Markdown parsing and rendering (apple/swift-markdown)"
        case "lottie": return "Animated vector illustrations (airbnb/lottie-spm)"
        case "kingfisher": return "Image downloading and caching (onevcat/Kingfisher)"
        case "alamofire": return "HTTP networking (Alamofire/Alamofire)"
        case "keychainaccess": return "Keychain wrapper for secrets (kishikawakatsumi/KeychainAccess)"
        case "sqlite": return "SQLite database access (stephencelis/SQLite.swift)"
        default: return "Swift package from GitHub"
        }
    }

    static let curated: [SwiftPackageDependency] = [
        SwiftPackageDependency(name: "Markdown", url: "https://github.com/apple/swift-markdown.git", fromVersion: "0.4.0", productName: "Markdown"),
        SwiftPackageDependency(name: "Lottie", url: "https://github.com/airbnb/lottie-spm.git", fromVersion: "4.5.0", productName: "Lottie"),
        SwiftPackageDependency(name: "Kingfisher", url: "https://github.com/onevcat/Kingfisher.git", fromVersion: "7.10.0", productName: "Kingfisher"),
        SwiftPackageDependency(name: "Alamofire", url: "https://github.com/Alamofire/Alamofire.git", fromVersion: "5.9.0", productName: "Alamofire"),
        SwiftPackageDependency(name: "KeychainAccess", url: "https://github.com/kishikawakatsumi/KeychainAccess.git", fromVersion: "4.2.2", productName: "KeychainAccess"),
        SwiftPackageDependency(name: "SQLite", url: "https://github.com/stephencelis/SQLite.swift.git", fromVersion: "0.15.3", productName: "SQLite"),
    ]

    init(name: String, url: String, fromVersion: String, productName: String) {
        self.name = name
        self.url = url
        self.fromVersion = fromVersion
        self.productName = productName
    }

    /// Validation for user-entered and AI-declared packages. Only HTTPS GitHub
    /// repository URLs, semantic versions and plain Swift module product names
    /// are accepted so generated YAML and package resolution stay safe.
    var validationError: String? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedName.range(of: #"^[A-Za-z][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil else {
            return "Package name must start with a letter and contain only letters, numbers, underscores or hyphens."
        }
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.contains(where: { $0.isWhitespace || "|\"\\'<>()".contains($0) }),
              let components = URLComponents(string: trimmedURL),
              let scheme = components.scheme?.lowercased(), scheme == "https",
              let host = components.host?.lowercased(), host == "github.com" || host == "www.github.com" else {
            return "SPM packages must use an HTTPS github.com repository URL."
        }
        let pathParts = components.path.split(separator: "/").filter { !$0.isEmpty }
        guard pathParts.count >= 2 else {
            return "SPM package URL must include the GitHub owner and repository (https://github.com/owner/repo.git)."
        }
        let version = fromVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.-]+)?$"#, options: .regularExpression) != nil else {
            return "SPM package version must be a semantic version such as 1.2.3 (MAJOR.MINOR.PATCH)."
        }
        let product = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard product.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else {
            return "SPM product name must be a valid Swift module name (letters, numbers or underscore, starting with a letter or underscore)."
        }
        return nil
    }

    var isValid: Bool { validationError == nil }

    /// Builds a validated dependency from URL/version/product values. The
    /// package key (`name`) is derived from the product name.
    static func make(url: String, fromVersion: String, productName: String) -> SwiftPackageDependency? {
        let product = productName.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = SwiftPackageDependency(
            name: sanitizedPackageName(from: product),
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            fromVersion: fromVersion.trimmingCharacters(in: .whitespacesAndNewlines),
            productName: product
        )
        return candidate.isValid ? candidate : nil
    }

    static func sanitizedPackageName(from raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .map { character -> Character in
                if character.isLetter || character.isNumber || character == "_" || character == "-" { return character }
                return "-"
            }
        var value = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        if value.isEmpty { value = "Package" }
        if let first = value.first, first.isNumber { value = "P" + value }
        return value
    }

    /// Merges packages preserving first-seen order and removing duplicates by
    /// package name or URL; only valid packages are kept.
    static func merged(_ packages: [SwiftPackageDependency]) -> [SwiftPackageDependency] {
        var seenNames = Set<String>()
        var seenURLs = Set<String>()
        var result: [SwiftPackageDependency] = []
        for pkg in packages where pkg.isValid {
            let name = pkg.name.lowercased()
            let urlKey = pkg.url.lowercased()
            if seenNames.contains(name) || seenURLs.contains(urlKey) { continue }
            seenNames.insert(name)
            seenURLs.insert(urlKey)
            result.append(pkg)
        }
        return result
    }

    // MARK: - AI declarations

    /// Parses `===PACKAGE: <https-github-url> | <version> | <product>===`
    /// lines from an agent response. Invalid lines are returned separately so
    /// Agent output can explain why they were ignored.
    static func parseDeclarations(in raw: String) -> (packages: [SwiftPackageDependency], invalid: [String]) {
        var valid: [SwiftPackageDependency] = []
        var invalid: [String] = []
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.uppercased().hasPrefix("===PACKAGE:") else { continue }
            guard let declaration = declarationPayload(from: trimmed) else {
                invalid.append("\(trimmed) — malformed declaration; expected ===PACKAGE: <https-github-url> | <version> | <product>===")
                continue
            }
            switch parseDeclarationPayload(declaration) {
            case .success(let package):
                if valid.contains(where: { $0.name.lowercased() == package.name.lowercased() || $0.url.lowercased() == package.url.lowercased() }) {
                    continue
                }
                valid.append(package)
            case .failure(let error):
                invalid.append("\(trimmed) — \(error.reason)")
            }
        }
        return (valid, invalid)
    }

    static func parsePackages(_ raw: String) -> [SwiftPackageDependency] {
        parseDeclarations(in: raw).packages
    }

    static func declarationPayload(from line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        var rest = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        if rest.hasSuffix("===") { rest = String(rest.dropLast(3)).trimmingCharacters(in: .whitespaces) }
        return rest.isEmpty ? nil : rest
    }

    static func parseDeclarationPayload(_ payload: String) -> Result<SwiftPackageDependency, SwiftPackageDeclarationError> {
        let parts = payload.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3 else {
            return .failure(SwiftPackageDeclarationError(reason: "expected three fields separated by | (URL | version | product)"))
        }
        let url = parts[0]
        let version = parts[1]
        let product = parts[2]
        guard !url.isEmpty, !version.isEmpty, !product.isEmpty else {
            return .failure(SwiftPackageDeclarationError(reason: "URL, version and product are all required"))
        }
        let candidate = SwiftPackageDependency(name: sanitizedPackageName(from: product), url: url, fromVersion: version, productName: product)
        if let issue = candidate.validationError { return .failure(SwiftPackageDeclarationError(reason: issue)) }
        return .success(candidate)
    }

    /// Convenience for CLI flags: `https://github.com/owner/repo.git|1.2.3|Product`.
    static func parseFlag(_ raw: String) -> SwiftPackageDependency? {
        switch parseDeclarationPayload(raw) {
        case .success(let package): return package
        case .failure: return nil
        }
    }

    // MARK: - project.yml

    /// Top-level `packages:` block for a newly generated project.yml. Empty when
    /// no packages are selected.
    static func projectYMLBlock(for packages: [SwiftPackageDependency]) -> [String] {
        let valid = merged(packages)
        guard !valid.isEmpty else { return [] }
        var lines = ["packages:"]
        for pkg in valid {
            lines += [
                "  \(pkg.name):",
                "    url: \"\(pkg.url)\"",
                "    from: \"\(pkg.fromVersion)\"",
            ]
        }
        return lines
    }

    /// Dependencies list items added to the app target in project.yml.
    static func targetDependencyLines(for packages: [SwiftPackageDependency]) -> [String] {
        merged(packages).flatMap { pkg in
            [
                "      - package: \(pkg.name)",
                "        product: \(pkg.productName)",
            ]
        }
    }

    /// Reads packages already declared in a project.yml (top-level `packages:`
    /// block plus product names from target dependencies).
    static func declared(in projectYML: String) -> [SwiftPackageDependency] {
        let lines = projectYML.components(separatedBy: "\n")
        guard let packagesIndex = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "packages:" && !$0.hasPrefix(" ") && !$0.hasPrefix("\t") }) else {
            return []
        }
        var productsByName: [String: String] = [:]
        for (index, line) in lines.enumerated() where line.contains("- package:") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let name = trimmed.replacingOccurrences(of: "- package:", with: "").trimmingCharacters(in: .whitespaces)
            if index + 1 < lines.count {
                let next = lines[index + 1].trimmingCharacters(in: .whitespaces)
                if next.hasPrefix("product:") {
                    productsByName[name] = next.replacingOccurrences(of: "product:", with: "").trimmingCharacters(in: .whitespaces)
                }
            }
        }
        var result: [SwiftPackageDependency] = []
        var currentName: String?
        var currentURL = ""
        var currentVersion = ""
        func flush() {
            guard let name = currentName, !currentURL.isEmpty, !currentVersion.isEmpty else {
                currentName = nil; currentURL = ""; currentVersion = ""
                return
            }
            let candidate = SwiftPackageDependency(name: name, url: currentURL, fromVersion: currentVersion, productName: productsByName[name] ?? name)
            if candidate.isValid { result.append(candidate) }
            currentName = nil; currentURL = ""; currentVersion = ""
        }
        for line in lines[(packagesIndex + 1)...] {
            if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") {
                break
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = line.prefix(while: { $0 == " " }).count
            if indent == 2, trimmed.hasSuffix(":") {
                flush()
                currentName = String(trimmed.dropLast())
            } else if indent >= 4, let colon = trimmed.firstIndex(of: ":") {
                let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
                let value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                if key == "url" { currentURL = value }
                if key == "from" || key == "exact" || key == "version" { currentVersion = value }
            }
        }
        flush()
        return merged(result)
    }

    /// Adds new packages to an existing project.yml (`packages:` block and the
    /// app target `dependencies:` block). Returns the unchanged YAML when no
    /// new valid package needs to be added.
    static func addingToProjectYML(_ projectYML: String, packages: [SwiftPackageDependency], appName: String) -> String {
        let existing = declared(in: projectYML)
        let existingNames = Set(existing.map { $0.name.lowercased() })
        let newPackages = merged(packages).filter { !existingNames.contains($0.name.lowercased()) }
        guard !newPackages.isEmpty else { return projectYML }

        var lines = projectYML.components(separatedBy: "\n")
        let newBlocks = newPackages.map { pkg in
            [
                "  \(pkg.name):",
                "    url: \"\(pkg.url)\"",
                "    from: \"\(pkg.fromVersion)\"",
            ]
        }.flatMap { $0 }

        if let packagesIndex = lines.firstIndex(where: { $0 == "packages:" }) {
            var sectionEnd = packagesIndex + 1
            while sectionEnd < lines.count {
                let line = lines[sectionEnd]
                if !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") { break }
                sectionEnd += 1
            }
            while sectionEnd > packagesIndex + 1 && lines[sectionEnd - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                sectionEnd -= 1
            }
            lines.insert(contentsOf: newBlocks, at: sectionEnd)
        } else if let targetsIndex = lines.firstIndex(where: { $0 == "targets:" }) {
            lines.insert(contentsOf: ["packages:"] + newBlocks, at: targetsIndex)
        } else {
            if lines.last?.isEmpty == false { lines.append("") }
            lines.append(contentsOf: ["packages:"] + newBlocks)
        }

        // Add target dependencies for packages that are not already listed.
        let depBlock = newPackages.flatMap { pkg in
            [
                "      - package: \(pkg.name)",
                "        product: \(pkg.productName)",
            ]
        }
        let targetLine = "  \(appName):"
        if let targetIndex = lines.firstIndex(where: { $0 == targetLine }) {
            let nextTargetIndex: Int = {
                var index = targetIndex + 1
                while index < lines.count {
                    let line = lines[index]
                    if !line.isEmpty, line.hasPrefix("  "), !line.hasPrefix("   "), line.hasSuffix(":") { return index }
                    if !line.isEmpty, !line.hasPrefix(" ") { return index }
                    index += 1
                }
                return lines.count
            }()
            if let depsIndex = lines[targetIndex..<nextTargetIndex].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "dependencies:" && $0.hasPrefix("    ") && !$0.hasPrefix("     ") }) {
                var depsEnd = depsIndex + 1
                while depsEnd < nextTargetIndex {
                    let line = lines[depsEnd]
                    if !line.trimmingCharacters(in: .whitespaces).isEmpty, !line.hasPrefix("      ") { break }
                    depsEnd += 1
                }
                lines.insert(contentsOf: depBlock, at: depsEnd)
            } else if let settingsIndex = lines[targetIndex..<nextTargetIndex].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "settings:" && $0.hasPrefix("    ") && !$0.hasPrefix("     ") }) {
                lines.insert(contentsOf: ["    dependencies:"] + depBlock, at: settingsIndex)
            }
        }
        let joined = lines.joined(separator: "\n")
        return joined.hasSuffix("\n") || !projectYML.hasSuffix("\n") ? joined : joined + "\n"
    }

    // MARK: - Agent prompt

    static func promptSection(selected: [SwiftPackageDependency]) -> String {
        var text = "\n\nSwift Package Manager (SPM) dependencies:\n"
        let chosen = merged(selected)
        if chosen.isEmpty {
            text += "- No packages are pre-selected in project.yml.\n"
        } else {
            text += "- Already available in project.yml (import these product modules; do not declare them again):\n"
            for pkg in chosen {
                text += "  • \(pkg.name): import \(pkg.productName) — \(pkg.url) (from \(pkg.fromVersion))\n"
            }
        }
        text += "- Curated packages you may request (prefer these exact URLs, versions and product names):\n"
        for pkg in curated {
            text += "  • \(pkg.name): \(pkg.url) | \(pkg.fromVersion) | \(pkg.productName) — \(pkg.summary)\n"
        }
        text += """
        - If the app genuinely needs a third-party Swift package not already available, request it by adding a line outside the file blocks in this exact format:
          ===PACKAGE: https://github.com/owner/repo.git | 1.2.3 | ProductName===
        - Rules: HTTPS github.com repository URL only; semantic version MAJOR.MINOR.PATCH; exact Swift module product name; at most 4 new packages per response; do not declare an already available package and never edit project.yml yourself. The app validates each declaration and writes it to project.yml before XcodeGen.
        - Only import a product module after it is pre-selected or requested with ===PACKAGE:=== in the same response. Prefer SwiftUI, Foundation and Observation when no package is needed.
        - Note: swift-markdown defines its own `Text` type; when importing Markdown, qualify text views as `SwiftUI.Text(...)` to avoid ambiguity.
        """
        return text
    }
}

/// Persists the user's selected SPM packages in the settings SQLite database
/// (key `project.spmPackages.v1`) so the picker survives app restarts and
/// separate drafts; drafts also snapshot the selection in `.iosproject`.
enum SwiftPackageSelectionStore {
    static let storageKey = "project.spmPackages.v1"

    static func load() -> [SwiftPackageDependency] {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([SwiftPackageDependency].self, from: data) else {
            return []
        }
        return SwiftPackageDependency.merged(decoded)
    }

    static func save(_ packages: [SwiftPackageDependency]) {
        let merged = SwiftPackageDependency.merged(packages)
        if merged.isEmpty {
            SettingsDatabase.remove(forKey: storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(merged) {
            _ = SettingsDatabase.set(data, forKey: storageKey)
        }
    }
}
