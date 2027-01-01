import Foundation

// Moved from CodingAgent.swift — same type, split for maintainability.
extension CodingAgent {
    static func validateAdaptFiles(_ rawFiles: [AgentFile], appName: String, frameworkPluginID: String? = nil) throws -> [AgentFile] {
        try validate(rawFiles, appName: appName, adapting: true, frameworkPluginID: frameworkPluginID)
    }

    /// Test seams for framework validation/prompt tests.
    static func validateFilesForTesting(_ rawFiles: [AgentFile], appName: String, adapting: Bool = false, frameworkPluginID: String? = nil) throws -> [AgentFile] {
        try validate(rawFiles, appName: appName, adapting: adapting, frameworkPluginID: frameworkPluginID)
    }

    /// Deterministic developer-style repair pass applied before `swiftc -parse`.
    /// Swift multiline string literals require every non-blank content line to
    /// be indented at least as far as the closing `"""` delimiter. Models often
    /// emit a shorter indent on one content line; adding the closing delimiter's
    /// indentation preserves the runtime string exactly (Swift strips that same
    /// indentation from every line) and turns a syntax failure into valid source.
    static func autoRepairSwiftFiles(_ files: [AgentFile]) -> (files: [AgentFile], repairs: [String]) {
        var repaired: [AgentFile] = []
        var repairs: [String] = []
        for file in files {
            guard file.path.lowercased().hasSuffix(".swift") else {
                repaired.append(file)
                continue
            }
            let result = autoRepairMultilineStrings(in: file.contents)
            if result.changed {
                repaired.append(AgentFile(path: file.path, contents: result.contents))
                repairs.append("\(file.path) multiline string indentation at line \(result.lines.map(String.init).joined(separator: ", "))")
            } else {
                repaired.append(file)
            }
        }
        return (repaired, repairs)
    }

    /// Extracts the source lines around compiler diagnostics so the correction
    /// prompt can show the offending code and fix it like a developer would.
    static func diagnosticContext(for failure: String, files: [AgentFile]) -> String {
        let pattern = #"([A-Za-z0-9_./+\-]+\.swift):(\d+)(?::\d+)?:\s*error:"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return "" }
        let ns = failure as NSString
        let matches = regex.matches(in: failure, range: NSRange(location: 0, length: ns.length))
        var sections: [String] = []
        for match in matches.prefix(2) {
            guard match.numberOfRanges >= 3 else { continue }
            let path = ns.substring(with: match.range(at: 1))
            guard let lineNumber = Int(ns.substring(with: match.range(at: 2))) else { continue }
            guard let file = files.first(where: { $0.path.caseInsensitiveCompare(path) == .orderedSame || $0.path.lowercased().hasSuffix("/" + path.lowercased()) }) else { continue }
            let sourceLines = file.contents.components(separatedBy: "\n")
            let lower = max(1, lineNumber - 8)
            let upper = min(sourceLines.count, lineNumber + 8)
            var snippet: [String] = []
            for number in lower...upper {
                let marker = number == lineNumber ? ">>" : "  "
                snippet.append("\(marker) \(number): \(sourceLines[number - 1])")
            }
            sections.append("--- \(file.path) around line \(lineNumber) ---\n" + snippet.joined(separator: "\n"))
        }
        return sections.joined(separator: "\n\n")
    }

    /// Runs the Swift parser over the generated files so syntax errors are
    /// caught before XcodeGen and Xcode see the project. It is a parse-only
    /// check (no type checking / SDK linking), so it works without a simulator
    /// build. Returns nil when swiftc is unavailable or when the files parse.
    static func swiftSyntaxIssue(for files: [AgentFile]) async -> String? {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/swiftc") else { return nil }
        return await Task.detached(priority: .utility) {
            runSwiftParse(files)
        }.value
    }

    static func runSwiftParse(_ files: [AgentFile]) -> String? {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("ios-builder-parse-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: folder) }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in files {
                let destination = folder.appendingPathComponent(file.path)
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.contents.write(to: destination, atomically: true, encoding: .utf8)
            }
        } catch {
            return nil
        }
        let swiftFiles = files.filter { $0.path.lowercased().hasSuffix(".swift") }
        guard !swiftFiles.isEmpty else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
        process.arguments = ["-parse"] + swiftFiles.map(\.path)
        process.currentDirectoryURL = folder
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        // Drain stderr before waiting so a large compiler error output cannot
        // fill the pipe buffer and deadlock the child process.
        let data = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        let errors = text.split(whereSeparator: { $0.isNewline }).map(String.init).filter { $0.contains("error:") }
        if process.terminationStatus == 0 && errors.isEmpty { return nil }
        if !errors.isEmpty {
            return errors.prefix(6).joined(separator: " | ")
        }
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return collapsed.isEmpty ? "swiftc -parse exited with status \(process.terminationStatus)" : String(collapsed.prefix(300))
    }

    // MARK: - Validation

    static func validate(_ rawFiles: [AgentFile], appName: String, adapting: Bool = false, frameworkPluginID: String? = nil) throws -> [AgentFile] {
        guard !rawFiles.isEmpty else {
            throw AgentError.invalidResponse("The model returned no files.")
        }
        guard rawFiles.count <= maxFiles else {
            throw AgentError.invalidResponse("The model returned more than \(maxFiles) files.")
        }
        if let frameworkPluginID, FrameworkSupport.isFrameworkProject(frameworkPluginID) {
            return try validateFrameworkFiles(rawFiles, appName: appName, adapting: adapting, frameworkPluginID: frameworkPluginID)
        }
        let minimumFiles = adapting ? 1 : 4
        guard rawFiles.count >= minimumFiles else {
            throw AgentError.invalidResponse(adapting
                ? "The model returned no file changes."
                : "The model returned only \(rawFiles.count) file(s); a real app needs App/ContentView plus separate model, view, component and/or store files.")
        }
        let folderPrefixes = ["Models/", "Views/", "Components/", "Store/"]
        var seen = Set<String>()
        var files: [AgentFile] = []
        var totalBytes = 0
        for file in rawFiles {
            let path = normalizedPath(file.path)
            guard !path.isEmpty else {
                throw AgentError.invalidResponse("The model returned a file with an empty path.")
            }
            let trimmedContents = file.contents.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.contains("§§include") || trimmedContents.contains("§§include(")
                || trimmedContents.hasPrefix("§§") || trimmedContents.range(of: #"^(§§|@)?\s*include\s*\(.+\)\s*$"#, options: .regularExpression) != nil {
                throw AgentError.invalidResponse("\(path.isEmpty ? "The reply" : path): a file was referenced instead of pasted. The app cannot read files from your workspace or documents folder — paste the complete Swift source inside each ===FILE: block (no §§include, @include or path references).")
            }
            guard !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\") else {
                throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
            }
            let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let testsPrefix = UnitTestSupport.testTargetName(for: appName) + "/"
            let isTestFile = path.hasPrefix(testsPrefix)
            if isTestFile {
                if let issue = UnitTestSupport.testPathValidationError(path, appName: appName) {
                    throw AgentError.invalidResponse(issue)
                }
            } else {
                guard components.count <= 4, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                    throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
                }
            }
            guard path.hasSuffix(".swift") else {
                throw AgentError.invalidResponse("The model returned a non-Swift file: \(path).")
            }
            guard path != "App/\(appName)App.swift" else {
                throw AgentError.invalidResponse("The model must not replace App/\(appName)App.swift.")
            }
            guard seen.insert(path).inserted else {
                throw AgentError.invalidResponse("The model returned a duplicate file: \(path).")
            }
            let contents = file.contents
            guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentError.invalidResponse("The model returned an empty file: \(path).")
            }
            if isTestFile, let issue = UnitTestSupport.testSourceValidationError(contents, path: path) {
                throw AgentError.invalidResponse(issue)
            }
            guard contents.range(of: #"@main\b"#, options: .regularExpression) == nil else {
                throw AgentError.invalidResponse("The model included a second @main entry point in \(path).")
            }
            totalBytes += contents.utf8.count
            guard totalBytes <= maxTotalBytes else {
                throw AgentError.invalidResponse("The generated source is too large.")
            }
            files.append(AgentFile(path: path, contents: contents))
        }
        if let contentView = files.first(where: { $0.path == "App/ContentView.swift" }) {
            guard contentView.contents.range(of: #"\bstruct\s+ContentView\s*:\s*View\b"#, options: .regularExpression) != nil else {
                throw AgentError.invalidResponse("App/ContentView.swift must define struct ContentView: View.")
            }
        } else if !adapting {
            throw AgentError.invalidResponse("The model did not return App/ContentView.swift.")
        }
        if !adapting {
            guard files.contains(where: { file in folderPrefixes.contains(where: { file.path.hasPrefix($0) }) }) else {
                throw AgentError.invalidResponse("The model did not use the scaffold folders (Models/, Views/, Components/, Store/).")
            }
        }
        return files
    }

    static func validateFrameworkFiles(_ rawFiles: [AgentFile], appName: String, adapting: Bool, frameworkPluginID: String) throws -> [AgentFile] {
        if FrameworkSupport.isGodot(frameworkPluginID) {
            return try validateGodotFiles(rawFiles, appName: appName, adapting: adapting, frameworkPluginID: frameworkPluginID)
        }
        var seen = Set<String>()
        var files: [AgentFile] = []
        var totalBytes = 0
        var swiftCount = 0
        var hasIndexHTML = false
        let webRoot = FrameworkSupport.webRoot(for: frameworkPluginID)
        for file in rawFiles {
            // Tauri v2 serves dist/, the other web frameworks serve www/. A
            // model that still answers with www/ is mapped to the framework's
            // real web root instead of failing the whole run.
            let path = FrameworkSupport.normalizedWebPath(normalizedPath(file.path), frameworkID: frameworkPluginID)
            guard !path.isEmpty else { throw AgentError.invalidResponse("The model returned a file with an empty path.") }
            guard !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\") else {
                throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
            }
            let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard components.count >= 2, components.count <= 8, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
            }
            let allowedWeb = FrameworkSupport.isWebFilePath(path, frameworkID: frameworkPluginID)
            let allowedSwift = path.hasSuffix(".swift") && FrameworkSupport.isAllowedPlaygroundPath(path, appName: appName, frameworkID: frameworkPluginID)
            guard allowedWeb || allowedSwift else {
                throw AgentError.invalidResponse("The model returned a file that is not allowed for the \(frameworkPluginID) framework: \(path). Use \(webRoot)/ (html, css, js, ts, json, svg) or the thin Swift bridge files.")
            }
            guard path != "App/\(appName)App.swift" else {
                throw AgentError.invalidResponse("The model must not replace App/\(appName)App.swift.")
            }
            guard seen.insert(path).inserted else {
                throw AgentError.invalidResponse("The model returned a duplicate file: \(path).")
            }
            let contents = file.contents
            guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentError.invalidResponse("The model returned an empty file: \(path).")
            }
            if path.hasSuffix(".swift") {
                guard contents.range(of: #"@main\b"#, options: .regularExpression) == nil else {
                    throw AgentError.invalidResponse("The model included a @main entry point in \(path). The app supplies the entry point.")
                }
                swiftCount += 1
            }
            if path == "\(webRoot)/index.html" { hasIndexHTML = true }
            totalBytes += contents.utf8.count
            guard totalBytes <= maxTotalBytes else { throw AgentError.invalidResponse("The generated source is too large.") }
            files.append(AgentFile(path: path, contents: contents))
        }
        guard !files.isEmpty else { throw AgentError.invalidResponse("The model returned no files.") }
        guard swiftCount <= 2 else {
            throw AgentError.invalidResponse("The framework response returned \(swiftCount) Swift files; only 1-2 thin bridge Swift files are allowed. Put the app UI and logic in \(webRoot)/.")
        }
        if !adapting {
            guard hasIndexHTML else {
                throw AgentError.invalidResponse("The framework response must include \(webRoot)/index.html as the web app entry point.")
            }
            guard files.contains(where: { FrameworkSupport.isWebFilePath($0.path, frameworkID: frameworkPluginID) }) else {
                throw AgentError.invalidResponse("The framework response must include web files under \(webRoot)/ (index.html, styles.css, app.js).")
            }
        }
        return files
    }

    /// Godot 4 file validation: only `godot/` files with allowed Godot
    /// extensions (`.gd`, `.tscn`, `.tres`, `.godot`, `.cfg`, `.json`, `.svg`,
    /// `.png`), no traversal, no Swift files, no duplicates, non-empty UTF-8.
    /// A new project must return at least one `.gd` script; export_presets.cfg
    /// and project.godot are only accepted inside godot/.
    static func validateGodotFiles(_ rawFiles: [AgentFile], appName: String, adapting: Bool, frameworkPluginID: String) throws -> [AgentFile] {
        var seen = Set<String>()
        var files: [AgentFile] = []
        var totalBytes = 0
        var scriptCount = 0
        for file in rawFiles {
            let path = normalizedPath(file.path)
            guard !path.isEmpty else { throw AgentError.invalidResponse("The model returned a file with an empty path.") }
            guard !path.hasPrefix("/"), !path.hasPrefix("~"), !path.contains("\\") else {
                throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
            }
            let components = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard components.count >= 2, components.count <= 8, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
                throw AgentError.invalidResponse("The model returned an unsafe file path: \(path).")
            }
            guard FrameworkSupport.isGodotFilePath(path, frameworkID: frameworkPluginID) else {
                throw AgentError.invalidResponse("The model returned a file that is not allowed for the \(frameworkPluginID) framework: \(path). Use godot/ with .gd, .tscn, .tres, .godot, .cfg, .json, .svg or .png only (no Swift files).")
            }
            guard seen.insert(path).inserted else {
                throw AgentError.invalidResponse("The model returned a duplicate file: \(path).")
            }
            let contents = file.contents
            guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AgentError.invalidResponse("The model returned an empty file: \(path).")
            }
            let ext = (path.lowercased() as NSString).pathExtension
            if ext == "gd" || ext == "tscn" { scriptCount += 1 }
            totalBytes += contents.utf8.count
            guard totalBytes <= maxTotalBytes else { throw AgentError.invalidResponse("The generated source is too large.") }
            files.append(AgentFile(path: path, contents: contents))
        }
        guard !files.isEmpty else { throw AgentError.invalidResponse("The model returned no files.") }
        if !adapting {
            guard files.contains(where: { $0.path.lowercased().hasSuffix(".gd") }) else {
                throw AgentError.invalidResponse("The Godot response must include at least one GDScript (.gd) file under godot/ (for example godot/scripts/Main.gd).")
            }
        }
        _ = scriptCount
        return files
    }
}
