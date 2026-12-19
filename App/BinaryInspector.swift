import Foundation

/// Deterministic, read-only analysis of an iOS app bundle, IPA, framework or
/// standalone Mach-O binary. This is the built-in equivalent of a binary
/// inspection skill: it runs fixed Apple command-line tools via Foundation
/// Process (never a shell) and produces a compact reference context for the
/// coding agent. No third-party dependencies and no writes outside a temporary
/// extraction folder that is always removed.
struct BinaryInspector: Sendable {
    let log: @Sendable (String) -> Void

    init(log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.log = log
    }

    func inspect(url: URL) async throws -> BinaryInspectionReport {
        let file = url.standardizedFileURL
        let logger = log
        return try await Task.detached(priority: .userInitiated) {
            try Self.inspectSync(url: file, log: logger)
        }.value
    }

    // MARK: - Synchronous pipeline

    private static func inspectSync(url: URL, log: @Sendable (String) -> Void) throws -> BinaryInspectionReport {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            throw BinaryInspectorError.inputNotFound(url.path)
        }

        var extractionRoot: URL?
        defer {
            if let root = extractionRoot {
                try? fm.removeItem(at: root)
            }
        }

        var workingURL = url
        var kind: BinaryInspectionReport.InputKind
        let ext = url.pathExtension.lowercased()

        if ext == "ipa" {
            log("Unzipping IPA…")
            let root = fm.temporaryDirectory.appendingPathComponent("ios-build-assistant-inspect-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true)
            extractionRoot = root
            let result = try runTool("/usr/bin/unzip", arguments: ["-q", "-o", url.path, "-d", root.path])
            guard result.status == 0 else {
                throw BinaryInspectorError.extractionFailed(result.stderr.isEmpty ? "unzip exited with code \(result.status)" : result.stderr)
            }
            guard let app = findAppBundle(in: root) else {
                throw BinaryInspectorError.appNotFoundInIPA(url.lastPathComponent)
            }
            workingURL = app
            kind = .ipa
        } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if ext == "framework" {
                kind = .framework
            } else {
                kind = .appBundle
            }
        } else {
            kind = .machO
        }

        // Locate bundle metadata and the main executable.
        let bundleRoot: URL? = (kind == .appBundle || kind == .framework || kind == .ipa) ? workingURL : nil
        let infoURL: URL? = bundleRoot.flatMap { bundle -> URL? in
            let direct = bundle.appendingPathComponent("Info.plist")
            let contents = bundle.appendingPathComponent("Contents/Info.plist")
            let resources = bundle.appendingPathComponent("Resources/Info.plist")
            if fm.fileExists(atPath: direct.path) { return direct }
            if fm.fileExists(atPath: contents.path) { return contents }
            if fm.fileExists(atPath: resources.path) { return resources }
            return nil
        }

        var plist: [String: Any] = [:]
        if let infoURL {
            log("Reading Info.plist…")
            do {
                let data = try Data(contentsOf: infoURL)
                let parsed = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                if let dictionary = parsed as? [String: Any] {
                    plist = dictionary
                } else {
                    log("Info.plist is not a dictionary — continuing with binary metadata only.")
                }
            } catch {
                log("Could not parse Info.plist (\(error.localizedDescription)) — continuing with binary metadata only.")
            }
        } else {
            log("Reading Info.plist… none found (standalone Mach-O binary).")
        }

        let bundleName = (bundleRoot?.deletingPathExtension().lastPathComponent)
            ?? (url.pathExtension.lowercased() == "ipa" ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent)
        let executableName = (plist["CFBundleExecutable"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let mainBinary = try locateMainBinary(bundle: bundleRoot, inputURL: url, executableName: executableName, fallbackName: bundleName, kind: kind, fileManager: fm)

        log("Checking FairPlay encryption…")
        let otoolLoad = try runTool("/usr/bin/otool", arguments: ["-l", mainBinary.path])
        let loadOutput = otoolLoad.stdout
        let cryptid = parseCryptid(fromLoadCommands: loadOutput) ?? 0
        if cryptid != 0 {
            log("FairPlay encryption detected (cryptid \(cryptid)) — stopping.")
            throw BinaryInspectorError.fairPlayEncrypted(cryptid: cryptid)
        }

        // Bundle metadata extracted from Info.plist.
        let bundleID = (plist["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"
        let displayName = (plist["CFBundleDisplayName"] as? String)
            ?? (plist["CFBundleName"] as? String)
            ?? bundleRoot?.deletingPathExtension().lastPathComponent
        let appName = ((plist["CFBundleName"] as? String)
            ?? (kind == .machO ? url.deletingPathExtension().lastPathComponent : bundleRoot?.deletingPathExtension().lastPathComponent)
            ?? displayName
            ?? bundleName).trimmingCharacters(in: .whitespacesAndNewlines)
        let minimumOS = (plist["MinimumOSVersion"] as? String)
            ?? (plist["LSMinimumSystemVersion"] as? String)
            ?? (plist["DTPlatformVersion"] as? String)
        let version = plist["CFBundleShortVersionString"] as? String
        let build = plist["CFBundleVersion"] as? String
        let ats = describeATS(plist["NSAppTransportSecurity"] as? [String: Any])
        let privacyKeys = plist.keys.filter { $0.contains("UsageDescription") }.sorted()
        let urlSchemes = extractURLSchemes(from: plist)
        let embeddedFrameworks = listEmbeddedFrameworks(bundleRoot: bundleRoot, fileManager: fm)

        // Linked libraries.
        log("Running otool -L (linked libraries)…")
        let linkResult = try runTool("/usr/bin/otool", arguments: ["-L", mainBinary.path])
        let linkedLibraries = parseLinkedLibraries(linkResult.stdout, mainBinaryPath: mainBinary.path)
        let thirdParty = linkedLibraries.filter { !isSystemLibrary($0) }

        // Exported symbols, demangled via Swift's demangler.
        log("Running nm + swift-demangle (exported symbols)…")
        let nmResult = try runTool("/usr/bin/nm", arguments: ["-gU", mainBinary.path])
        let demangled = demangleSymbols(nmResult.stdout, log: log)
        let exportedSymbols = parseSymbolNames(demangled)

        // Strings and high-signal patterns.
        log("Running strings -n 6 (endpoints, keys, views, errors)…")
        let stringsResult = try runTool("/usr/bin/strings", arguments: ["-n", "6", mainBinary.path])
        let filtered = filterStrings(stringsResult.stdout)

        var notes: [String] = []
        if kind == .machO { notes.append("Standalone Mach-O binary: no Info.plist or bundle resources were available.") }
        if kind == .framework { notes.append("Framework bundle: only its own binary and metadata were inspected.") }
        if nmResult.status != 0, exportedSymbols.isEmpty { notes.append("nm returned no readable exported symbols for this binary.") }
        if stringsResult.status != 0 { notes.append("strings returned a non-zero exit status.") }
        if linkResult.status != 0 { notes.append("otool -L returned a non-zero exit status.") }
        if displayName?.isEmpty == true, let fallback = bundleRoot?.deletingPathExtension().lastPathComponent {
            notes.append("CFBundleDisplayName missing — using \(fallback).")
        }

        log("Binary inspection finished: \(appName) · \(bundleID) · \(linkedLibraries.count) linked libraries · \(exportedSymbols.count) symbols · \(filtered.urls.count) URLs.")

        return BinaryInspectionReport(
            inputKind: kind,
            inputPath: url.path,
            appName: appName.isEmpty ? (displayName ?? bundleName) : appName,
            bundleID: bundleID,
            displayName: displayName,
            version: version,
            build: build,
            minimumOSVersion: minimumOS,
            appTransportSecurity: ats,
            privacyUsageDescriptions: privacyKeys,
            urlSchemes: urlSchemes,
            embeddedFrameworks: embeddedFrameworks,
            linkedLibraries: linkedLibraries,
            thirdPartyLibraries: thirdParty,
            cryptid: cryptid,
            exportedSymbols: exportedSymbols,
            urls: filtered.urls,
            apiPaths: filtered.apiPaths,
            jsonKeys: filtered.jsonKeys,
            viewNames: filtered.viewNames,
            errorMessages: filtered.errorMessages,
            notes: notes
        )
    }

    // MARK: - Bundle helpers

    private static func findAppBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        let payload = root.appendingPathComponent("Payload", isDirectory: true)
        if let entries = try? fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            if let app = entries.first(where: { $0.pathExtension.lowercased() == "app" }) { return app }
        }
        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator where url.pathExtension.lowercased() == "app" {
                return url
            }
        }
        return nil
    }

    private static func isMachOBinary(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4), data.count == 4 else { return false }
        let bytes = [UInt8](data)
        // 32/64-bit Mach-O (both byte orders) and universal/fat binaries.
        let magics: [[UInt8]] = [
            [0xfe, 0xed, 0xfa, 0xce], [0xce, 0xfa, 0xed, 0xfe],
            [0xfe, 0xed, 0xfa, 0xcf], [0xcf, 0xfa, 0xed, 0xfe],
            [0xca, 0xfe, 0xba, 0xbe], [0xbe, 0xba, 0xfe, 0xca],
            [0xca, 0xfe, 0xba, 0xbf], [0xbf, 0xba, 0xfe, 0xca],
        ]
        return magics.contains(bytes)
    }

    private static func locateMainBinary(bundle: URL?, inputURL: URL, executableName: String?, fallbackName: String, kind: BinaryInspectionReport.InputKind, fileManager fm: FileManager) throws -> URL {
        guard let bundle else {
            let values = try? inputURL.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true || fm.fileExists(atPath: inputURL.path) else {
                throw BinaryInspectorError.mainBinaryNotFound(inputURL.path)
            }
            guard isMachOBinary(at: inputURL) else {
                throw BinaryInspectorError.unsupportedInput(inputURL.lastPathComponent)
            }
            return inputURL
        }
        let candidates: [String] = [
            executableName.map { bundle.appendingPathComponent($0).path },
            executableName.map { bundle.appendingPathComponent("Contents/MacOS/\($0)").path },
            bundle.appendingPathComponent(fallbackName).path,
        ].compactMap { $0 }
        let frameworkBinary = bundle.appendingPathComponent(bundle.deletingPathExtension().lastPathComponent)
        var allCandidates = candidates
        allCandidates.append(frameworkBinary.path)
        if let discovered = try? fm.contentsOfDirectory(at: bundle.appendingPathComponent("Contents/MacOS", isDirectory: true), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).first(where: { !$0.hasDirectoryPath }) {
            allCandidates.append(discovered.path)
        }
        var foundExecutableNonMachO = false
        for candidate in allCandidates where fm.isExecutableFile(atPath: candidate) {
            if isMachOBinary(at: URL(fileURLWithPath: candidate)) {
                return URL(fileURLWithPath: candidate)
            }
            foundExecutableNonMachO = true
        }
        if let discovered = try? fm.contentsOfDirectory(at: bundle, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]).first(where: { url in
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isExecutableKey])
            return values?.isRegularFile == true && values?.isExecutable == true && url.pathExtension.lowercased() != "plist"
        }) {
            if isMachOBinary(at: discovered) { return discovered }
            foundExecutableNonMachO = true
        }
        if foundExecutableNonMachO {
            throw BinaryInspectorError.unsupportedInput(bundle.lastPathComponent)
        }
        throw BinaryInspectorError.mainBinaryNotFound(bundle.path)
    }

    private static func describeATS(_ ats: [String: Any]?) -> String? {
        guard let ats, !ats.isEmpty else { return "Not specified" }
        var parts: [String] = []
        func describe(_ value: Any) -> String {
            if let bool = value as? Bool { return bool ? "true" : "false" }
            if let number = value as? NSNumber { return number.boolValue ? "true" : "false" }
            if let string = value as? String { return string }
            if let dict = value as? [String: Any] {
                let keys = dict.keys.sorted().map { "\($0)=\(describe(dict[$0] ?? ""))" }
                return "{\(keys.joined(separator: ", "))}"
            }
            if let array = value as? [Any] { return "[\(array.map(describe).joined(separator: ", "))]" }
            return String(describing: value)
        }
        for key in ats.keys.sorted() {
            parts.append("\(key)=\(describe(ats[key] ?? ""))")
        }
        return parts.joined(separator: "; ")
    }

    private static func extractURLSchemes(from plist: [String: Any]) -> [String] {
        guard let urlTypes = plist["CFBundleURLTypes"] as? [[String: Any]] else { return [] }
        var schemes: [String] = []
        for type in urlTypes {
            if let list = type["CFBundleURLSchemes"] as? [String] {
                for scheme in list where !scheme.isEmpty && !schemes.contains(scheme) {
                    schemes.append(scheme)
                }
            }
        }
        return schemes.sorted()
    }

    private static func listEmbeddedFrameworks(bundleRoot: URL?, fileManager fm: FileManager) -> [String] {
        guard let bundleRoot else { return [] }
        var found: [String] = []
        let directories = [bundleRoot.appendingPathComponent("Frameworks", isDirectory: true),
                           bundleRoot.appendingPathComponent("Contents/Frameworks", isDirectory: true)]
        for dir in directories {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for entry in entries where entry.pathExtension.lowercased() == "framework" {
                let name = entry.deletingPathExtension().lastPathComponent
                if !found.contains(name) { found.append(name) }
            }
        }
        return found.sorted()
    }

    // MARK: - Mach-O helpers

    static func parseCryptid(fromLoadCommands output: String) -> Int? {
        var inEncryptionCommand = false
        var values: [Int] = []
        for rawLine in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("cmd LC_ENCRYPTION_INFO") {
                inEncryptionCommand = true
                continue
            }
            if inEncryptionCommand {
                if line.hasPrefix("cmd ") || line.hasPrefix("Load command ") {
                    inEncryptionCommand = false
                    continue
                }
                if line.hasPrefix("cryptid ") {
                    let value = line.dropFirst("cryptid ".count).trimmingCharacters(in: .whitespaces)
                    if let intValue = Int(value) { values.append(intValue) }
                }
            }
        }
        return values.max()
    }

    static func parseLinkedLibraries(_ output: String, mainBinaryPath: String) -> [String] {
        var libraries: [String] = []
        let mainName = URL(fileURLWithPath: mainBinaryPath).lastPathComponent
        for rawLine in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasSuffix(":") && line.contains(mainName) { continue }
            let path: String
            if let range = line.range(of: " (compatibility version") {
                path = String(line[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            } else {
                path = line
            }
            guard !path.isEmpty, path != mainBinaryPath else { continue }
            if path == mainName || path.hasPrefix("Archive :") || path.hasPrefix("Mach header") { continue }
            guard path.contains("/") || path.hasPrefix("@") else { continue }
            if !libraries.contains(path) { libraries.append(path) }
        }
        return libraries
    }

    static func isSystemLibrary(_ path: String) -> Bool {
        path.hasPrefix("/usr/lib/") || path.hasPrefix("/System/Library/") || path.hasPrefix("/Library/Apple/") || path.hasPrefix("/usr/lib/swift/")
    }

    private static func demangleSymbols(_ nmOutput: String, log: @Sendable (String) -> Void) -> String {
        guard !nmOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        do {
            let result = try runTool("/usr/bin/xcrun", arguments: ["swift-demangle", "--simplified"], stdin: nmOutput)
            if result.status == 0, !result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return result.stdout
            }
            log("swift-demangle returned an error — using raw symbol names.")
        } catch {
            log("swift-demangle unavailable (\(error.localizedDescription)) — using raw symbol names.")
        }
        return nmOutput
    }

    static func parseSymbolNames(_ demangledOutput: String) -> [String] {
        var symbols: [String] = []
        var seen = Set<String>()
        for rawLine in demangledOutput.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("/"), !line.contains("for architecture") else { continue }
            var pieces = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
            if let first = pieces.first, isHexAddress(first), pieces.count >= 3 {
                pieces.removeFirst()
            }
            if let first = pieces.first, first.count == 1, "TtDdBbSsUuWwIiVv".contains(first), pieces.count >= 2 {
                pieces.removeFirst()
            }
            var name = pieces.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            if name.hasPrefix("_$s") || name.hasPrefix("$s") || name.hasPrefix("_$S") || name.hasPrefix("_$e") || name.hasPrefix("_$") {
                // Demangler did not convert this symbol; keep the readable fallback.
                name = String(name.drop(while: { $0 == "_" }))
            }
            if name == "__mh_execute_header" || name == "_main" || name == "main" { continue }
            if name.count > 220 { name = String(name.prefix(220)) }
            if seen.insert(name).inserted { symbols.append(name) }
        }
        return symbols
    }

    private static func isHexAddress(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.allSatisfy { $0.isHexDigit }
    }

    // MARK: - Strings filtering

    private struct FilteredStrings {
        var urls: [String] = []
        var apiPaths: [String] = []
        var jsonKeys: [String] = []
        var viewNames: [String] = []
        var errorMessages: [String] = []
    }

    private static func filterStrings(_ output: String) -> FilteredStrings {
        var result = FilteredStrings()
        var seenURLs = Set<String>()
        var seenPaths = Set<String>()
        var seenKeys = Set<String>()
        var seenViews = Set<String>()
        var seenErrors = Set<String>()

        let urlRegex = try? NSRegularExpression(pattern: #"https?://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%{}-]+"#)
        let apiRegex = try? NSRegularExpression(pattern: #"(?<![A-Za-z0-9_])/(?:api|api/v[0-9]+|v[0-9]+|graphql|auth|login|logout|signup|register|users?|profile|items?|products?|orders?|payments?|messages?|notifications?|search|upload|download|feed|posts?|settings|accounts?|tokens?|refresh)(?:/[A-Za-z0-9_{}.:-]+)+"#, options: [.caseInsensitive])
        let jsonKeyRegex = try? NSRegularExpression(pattern: #""([A-Za-z_][A-Za-z0-9_-]{1,32})"\s*:"#)
        let viewRegex = try? NSRegularExpression(pattern: #"\b([A-Z][A-Za-z0-9_]{1,60}(?:ViewController|View|Screen|ViewModel|Controller|Store|Model|Service|Coordinator|Router|Scene|Window|Storyboard|Cell|Row))\b"#)
        let storyboardRegex = try? NSRegularExpression(pattern: #"\b([A-Za-z0-9_-]+)\.(storyboard|xib)\b"#)
        let noisePrefixes = ["/System/", "/usr/", "/Library/", "/private/", "/Applications/", "/Developer/", "/opt/", "/var/", "/etc/", "/bin/", "/sbin/", "/cores/", "@rpath/", "@executable_path/", "@loader_path/"]
        let noiseFragments = ["com.apple.", "dyld", "__TEXT", "__DATA", "__LINKEDIT", "LC_", "dyld_stub", ".dylib", ".framework/Versions", "arm64e", "CFBundle", "NSBundle"]
        let urlNoise = ["w3.org", "developer.apple.com", "apple.com/DTDs", "ns.adobe.com", "purl.org", "schemas.microsoft.com", "localhost:0"]
        let errorKeywords = ["error", "failed", "failure", "invalid", "required", "missing", "unable", "cannot", "can't", "not found", "unauthorized", "forbidden", "timed out", "timeout", "unavailable", "offline", "try again", "denied"]
        let systemViewPrefixes = ["UI", "NS", "CA", "CL", "MK", "SK", "GK", "AV", "WK", "PH", "QL", "SF", "XC", "MTK", "SCN", "ARSK", "RPSystem"]
        let systemViewNames: Set<String> = ["ViewController", "View", "Screen", "ViewModel", "Controller", "Store", "Model", "Service", "Coordinator", "Router", "Scene", "Window", "Storyboard", "Cell", "Row"]

        func cleanURL(_ raw: String) -> String {
            var value = raw
            while let last = value.last, ".,;:!?)'\"".contains(last) {
                value.removeLast()
            }
            return value
        }
        func captures(_ regex: NSRegularExpression?, in line: String) -> [String] {
            guard let regex else { return [] }
            let ns = line as NSString
            return regex.matches(in: line, range: NSRange(location: 0, length: ns.length)).compactMap { match in
                guard match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound else { return nil }
                return ns.substring(with: match.range(at: 1))
            }
        }

        for rawLine in output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = line.lowercased()
            guard line.count >= 6, line.count <= 800 else { continue }
            if noisePrefixes.contains(where: { line.hasPrefix($0) }) { continue }
            if noiseFragments.contains(where: { line.contains($0) }) { continue }

            if let regex = urlRegex {
                let ns = line as NSString
                for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let url = cleanURL(ns.substring(with: match.range))
                    guard url.count > 10, !urlNoise.contains(where: { url.lowercased().contains($0) }) else { continue }
                    if seenURLs.insert(url).inserted { result.urls.append(url) }
                }
            }

            for path in captures(apiRegex, in: line) where !path.contains("//") {
                if let first = path.split(separator: "/").first, noisePrefixes.contains(where: { "/\(first)/".hasPrefix($0) }) { continue }
                if seenPaths.insert(path).inserted { result.apiPaths.append(path) }
            }

            if line.contains("\"") && line.contains(":") {
                for key in captures(jsonKeyRegex, in: line) {
                    guard key.count >= 2, !noiseFragments.contains(where: { key.contains($0) }) else { continue }
                    if seenKeys.insert(key).inserted { result.jsonKeys.append(key) }
                }
            }

            if let regex = viewRegex {
                let ns = line as NSString
                for match in regex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let name = ns.substring(with: match.range(at: 1))
                    if !systemViewPrefixes.contains(where: { name.hasPrefix($0) }) && !systemViewNames.contains(name) {
                        if seenViews.insert(name).inserted { result.viewNames.append(name) }
                    }
                }
            } else {
                for name in captures(viewRegex, in: line) where seenViews.insert(name).inserted {
                    result.viewNames.append(name)
                }
            }
            for name in captures(storyboardRegex, in: line) {
                let candidate = "\(name).storyboard"
                if seenViews.insert(candidate).inserted { result.viewNames.append(candidate) }
            }

            if line.count >= 8, line.count <= 180,
               (line.contains(" ") || line.contains(":")),
               errorKeywords.contains(where: { lower.contains($0) }),
               !line.contains("NSLocalizedDescription"), !line.contains("com.apple") {
                let cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if seenErrors.insert(cleaned).inserted { result.errorMessages.append(cleaned) }
            }
        }

        result.urls = Array(result.urls.prefix(60))
        result.apiPaths = Array(result.apiPaths.prefix(60))
        result.jsonKeys = Array(result.jsonKeys.prefix(80))
        result.viewNames = Array(result.viewNames.prefix(60))
        result.errorMessages = Array(result.errorMessages.prefix(40))
        return result
    }

    // MARK: - Process execution (no shell)

    private struct ToolResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private static func runTool(_ executable: String, arguments: [String], stdin: String? = nil) throws -> ToolResult {
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appendingPathComponent("ios-build-assistant-tool-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }

        let stdoutURL = scratch.appendingPathComponent("stdout")
        let stderrURL = scratch.appendingPathComponent("stderr")
        fm.createFile(atPath: stdoutURL.path, contents: nil)
        fm.createFile(atPath: stderrURL.path, contents: nil)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
        let stderrHandle = try FileHandle(forWritingTo: stderrURL)
        var stdinHandle: FileHandle?
        defer {
            try? stdoutHandle.close()
            try? stderrHandle.close()
            try? stdinHandle?.close()
        }
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle
        if let stdin {
            let stdinURL = scratch.appendingPathComponent("stdin")
            try Data(stdin.utf8).write(to: stdinURL, options: .atomic)
            let handle = try FileHandle(forReadingFrom: stdinURL)
            stdinHandle = handle
            process.standardInput = handle
        } else {
            process.standardInput = FileHandle.nullDevice
        }

        do {
            try process.run()
        } catch {
            throw BinaryInspectorError.toolUnavailable(executable, error.localizedDescription)
        }
        process.waitUntilExit()
        try? stdoutHandle.synchronize()
        try? stderrHandle.synchronize()
        try? stdoutHandle.close()
        try? stderrHandle.close()
        try? stdinHandle?.close()
        stdinHandle = nil
        let stdoutData = (try? Data(contentsOf: stdoutURL)) ?? Data()
        let stderrData = (try? Data(contentsOf: stderrURL)) ?? Data()
        return ToolResult(
            status: process.terminationStatus,
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrData, as: UTF8.self)
        )
    }
}

// MARK: - Errors

enum BinaryInspectorError: LocalizedError {
    case inputNotFound(String)
    case unsupportedInput(String)
    case extractionFailed(String)
    case appNotFoundInIPA(String)
    case mainBinaryNotFound(String)
    case fairPlayEncrypted(cryptid: Int)
    case toolUnavailable(String, String)

    var errorDescription: String? {
        switch self {
        case .inputNotFound(let path):
            return "The reference app or binary was not found at \(path)."
        case .unsupportedInput(let description):
            return "Unsupported reference input: \(description). Choose an .ipa, .app bundle, .framework or Mach-O binary."
        case .extractionFailed(let detail):
            return "Could not unzip the IPA for inspection: \(detail)"
        case .appNotFoundInIPA(let name):
            return "The IPA \(name) does not contain an .app bundle inside Payload/."
        case .mainBinaryNotFound(let name):
            return "No executable Mach-O binary was found inside \(name)."
        case .fairPlayEncrypted(let cryptid):
            return "This binary is FairPlay-encrypted (cryptid \(cryptid)). App Store-encrypted binaries cannot be inspected — choose an unencrypted simulator, ad-hoc or local build."
        case .toolUnavailable(let tool, let detail):
            return "Could not run \(tool): \(detail)"
        }
    }
}

// MARK: - Report

struct BinaryInspectionReport: Codable, Equatable, Sendable {
    enum InputKind: String, Codable, Sendable {
        case ipa = "IPA"
        case appBundle = ".app bundle"
        case framework = ".framework"
        case machO = "Mach-O binary"
    }

    let inputKind: InputKind
    let inputPath: String
    let appName: String
    let bundleID: String
    let displayName: String?
    let version: String?
    let build: String?
    let minimumOSVersion: String?
    let appTransportSecurity: String?
    let privacyUsageDescriptions: [String]
    let urlSchemes: [String]
    let embeddedFrameworks: [String]
    let linkedLibraries: [String]
    let thirdPartyLibraries: [String]
    let cryptid: Int
    let exportedSymbols: [String]
    let urls: [String]
    let apiPaths: [String]
    let jsonKeys: [String]
    let viewNames: [String]
    let errorMessages: [String]
    let notes: [String]

    var isFairPlayEncrypted: Bool { cryptid != 0 }

    /// Compact Markdown reference for the coding agent. Always starts with the
    /// REFERENCE BINARY ANALYSIS header and never exceeds `maxCharacters`.
    func formattedContext(maxCharacters: Int = 7000) -> String {
        guard maxCharacters > 0 else { return "" }
        let header = "=== REFERENCE BINARY ANALYSIS ==="
        var lines: [String] = [header]
        lines.append("Input: \(appName) (\(inputKind.rawValue))")
        lines.append("Bundle ID: \(bundleID)")
        if let displayName, !displayName.isEmpty, displayName != appName { lines.append("Display name: \(displayName)") }
        var versionLine = "Version: \(version ?? "unknown")"
        if let build, !build.isEmpty { versionLine += " (build \(build))" }
        lines.append(versionLine)
        lines.append("Minimum iOS: \(minimumOSVersion ?? "unknown")")
        lines.append("FairPlay DRM: not encrypted (cryptid \(cryptid))")
        if let ats = appTransportSecurity { lines.append("App Transport Security: \(ats)") }
        appendList(&lines, title: "Privacy usage descriptions", items: privacyUsageDescriptions, limit: 12)
        appendList(&lines, title: "URL schemes", items: urlSchemes, limit: 10)
        appendList(&lines, title: "Embedded frameworks", items: embeddedFrameworks, limit: 15)
        if !thirdPartyLibraries.isEmpty {
            appendList(&lines, title: "Third-party linked libraries", items: thirdPartyLibraries, limit: 20)
        }
        let systemLibraries = linkedLibraries.filter { BinaryInspector.isSystemLibrary($0) }
        appendList(&lines, title: "System linked libraries", items: systemLibraries, limit: 12)
        appendList(&lines, title: "Exported symbols (demangled)", items: exportedSymbols, limit: 35)
        appendList(&lines, title: "URLs", items: urls, limit: 20)
        appendList(&lines, title: "API paths", items: apiPaths, limit: 20)
        appendList(&lines, title: "JSON keys", items: jsonKeys, limit: 25)
        appendList(&lines, title: "Views / storyboards", items: viewNames, limit: 20)
        appendList(&lines, title: "Error messages", items: errorMessages, limit: 15)
        appendList(&lines, title: "Notes", items: notes, limit: 8)
        let full = lines.joined(separator: "\n")
        if full.count <= maxCharacters { return full }
        let suffix = "\n… [truncated to fit context budget]"
        guard maxCharacters > suffix.count else { return String(header.prefix(maxCharacters)) }
        return String(full.prefix(maxCharacters - suffix.count)) + suffix
    }

    private func appendList(_ lines: inout [String], title: String, items: [String], limit: Int) {
        guard !items.isEmpty else { return }
        let shown = items.prefix(limit)
        let more = items.count > limit ? " (+\(items.count - limit) more)" : ""
        lines.append("\(title) (\(items.count))\(more):")
        for item in shown {
            lines.append("- \(item.replacingOccurrences(of: "\n", with: " "))")
        }
    }
}
