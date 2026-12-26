import Foundation

/// One failing unit test parsed from an `xcodebuild test` transcript.
struct UnitTestFailure: Equatable {
    let name: String
    let message: String
}

/// Pass/fail totals parsed from `xcodebuild test` output. Supports both
/// classic XCTest `Test Case ... passed/failed` lines and Swift Testing
/// `✔ Test ... passed` / `✘ Test ... failed` lines.
struct UnitTestRunSummary: Equatable {
    let total: Int
    let passed: Int
    let failed: Int
    let failures: [UnitTestFailure]

    var allPassed: Bool { total > 0 && failed == 0 }

    var summaryText: String {
        if total == 0 { return "No tests ran" }
        let noun = total == 1 ? "test" : "tests"
        if failed == 0 {
            return "All \(total) \(noun) passed"
        }
        return "\(failed) of \(total) \(noun) failed"
    }
}

/// Pure helpers for the optional `<AppName>Tests` Swift Testing target:
/// XcodeGen project.yml generation/repair, safe test-path validation, starter
/// test files, `xcodebuild test` arguments and result parsing. Kept free of
/// SwiftUI/AppKit so the standalone profile test subset can compile and test it.
enum UnitTestSupport {
    // MARK: - Target names and starter files

    static func testTargetName(for appName: String) -> String {
        "\(sanitizedAppName(appName))Tests"
    }

    static func testDirectoryName(for appName: String) -> String {
        testTargetName(for: appName)
    }

    static func starterTestFile(appName: String) -> String {
        let name = sanitizedAppName(appName)
        return """
        import Testing

        @testable import \(name)

        @Suite("\(name) Tests")
        struct \(name)Tests {
            @Test("Starter sanity check")
            func starterSanityCheck() {
                #expect(Bool(true))
            }
        }

        """
    }

    // MARK: - XcodeGen project.yml

    static func appSchemeBlock(includeTests: Bool, testTargetName: String) -> String {
        if includeTests {
            return """
                scheme:
                  testTargets:
                    - \(testTargetName)
            """
        }
        return "    scheme: {}"
    }

    /// The `bundle.unit-test` target block indented for XcodeGen's `targets:`
    /// mapping. XcodeGen automatically sets TEST_HOST / BUNDLE_LOADER for a
    /// unit-test target that depends on the application target, so
    /// `xcodebuild test` works without opening Xcode.
    static func testTargetBlock(appName: String, bundleID: String, version: String, devicesFamily: String) -> String {
        let testsName = testTargetName(for: appName)
        return [
            "  \(testsName):",
            "    type: bundle.unit-test",
            "    platform: iOS",
            "    sources:",
            "      - \(testsName)",
            "    dependencies:",
            "      - target: \(sanitizedAppName(appName))",
            "    settings:",
            "      base:",
            "        PRODUCT_BUNDLE_IDENTIFIER: \(bundleID).tests",
            "        PRODUCT_NAME: \(testsName)",
            "        GENERATE_INFOPLIST_FILE: YES",
            "        MARKETING_VERSION: \(version)",
            "        CURRENT_PROJECT_VERSION: 1",
            "        SWIFT_VERSION: 5.0",
            "        TARGETED_DEVICE_FAMILY: \"\(devicesFamily)\"",
        ].joined(separator: "\n")
    }

    /// Inserts a target block at the end of the top-level `targets:` section
    /// instead of blindly appending to the end of the file. Pulled projects
    /// often have `schemes:` after `targets:`; appending there puts the target
    /// under schemes and makes XcodeGen fail.
    static func insertingTargetBlock(_ block: String, into yml: String) -> String {
        var lines = yml.components(separatedBy: "\n")
        guard let targetsIndex = lines.firstIndex(where: {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return trimmed == "targets:" && !$0.hasPrefix(" ") && !$0.hasPrefix("\t")
        }) else {
            var trimmed = yml
            while trimmed.hasSuffix("\n") { trimmed.removeLast() }
            return trimmed + "\n" + block + "\n"
        }
        var insertIndex = lines.count
        if targetsIndex + 1 < lines.count {
            for index in (targetsIndex + 1)..<lines.count {
                let line = lines[index]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                if !(line.hasPrefix(" ") || line.hasPrefix("\t")) {
                    insertIndex = index
                    break
                }
            }
        }
        // Trim trailing blank lines right before the insertion point so the
        // new block attaches to targets cleanly, then leave one separator line.
        while insertIndex > targetsIndex + 1, lines[insertIndex - 1].trimmingCharacters(in: .whitespaces).isEmpty {
            lines.remove(at: insertIndex - 1)
            insertIndex -= 1
        }
        var blockLines = block.components(separatedBy: "\n")
        blockLines.append("")
        lines.insert(contentsOf: blockLines, at: insertIndex)
        return lines.joined(separator: "\n")
    }

    /// Adds the test target to an explicit `schemes:` app scheme's
    /// `test.targets` list. Returns nil when there is no explicit scheme for
    /// the app (generated projects use the target `scheme:` syntax instead).
    static func addingTestTargetToExplicitScheme(in yml: String, appName: String, testsName: String) -> String? {
        var lines = yml.components(separatedBy: "\n")
        guard let schemesIndex = lines.firstIndex(where: {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return trimmed == "schemes:" && !$0.hasPrefix(" ") && !$0.hasPrefix("\t")
        }) else { return nil }
        // Find the app scheme block under schemes:.
        var schemeStart: Int?
        var schemeIndent = ""
        for index in (schemesIndex + 1)..<lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if !(line.hasPrefix(" ") || line.hasPrefix("\t")) { break }
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            if trimmed == "\(appName):" && (schemeStart == nil || indent.count < schemeIndent.count) {
                schemeStart = index
                schemeIndent = indent
            }
        }
        guard let start = schemeStart else { return nil }
        var end = lines.count
        for index in (start + 1)..<lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            if indent.count <= schemeIndent.count {
                let candidate = line.trimmingCharacters(in: .whitespaces)
                if candidate == "\(appName):" && indent == schemeIndent {
                    // Another scheme with the same name cannot exist; stop at next sibling.
                    end = index
                    break
                }
                if indent == schemeIndent {
                    // Next sibling scheme or top-level mapping.
                    end = index
                    break
                }
                if indent.count < schemeIndent.count { end = index; break }
            }
        }
        // Skip if already listed anywhere in this scheme block.
        let blockText = lines[start..<end].joined(separator: "\n")
        if blockText.range(of: #"(?m)^[ \t]*-[ \t]*\#(testsName)[ \t]*$"#, options: .regularExpression) != nil {
            return yml
        }
        let baseIndent = schemeIndent + "  "
        // Find a test: section inside the scheme.
        if let testIndex = (start + 1..<max(start + 1, end)).first(where: {
            lines[$0].trimmingCharacters(in: .whitespaces) == "test:"
        }) {
            let testIndent = String(lines[testIndex].prefix(while: { $0 == " " || $0 == "\t" }))
            let testEnd: Int = {
                for index in (testIndex + 1)..<end {
                    let line = lines[index]
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                    let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                    if indent.count <= testIndent.count { return index }
                }
                return end
            }()
            if let targetsIndex = (testIndex + 1..<max(testIndex + 1, testEnd)).first(where: {
                lines[$0].trimmingCharacters(in: .whitespaces) == "targets:"
            }) {
                let targetsIndent = String(lines[targetsIndex].prefix(while: { $0 == " " || $0 == "\t" }))
                var insertAt = targetsIndex + 1
                for index in (targetsIndex + 1)..<max(targetsIndex + 1, testEnd) {
                    let line = lines[index]
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                    let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                    if indent.count <= targetsIndent.count { break }
                    if trimmed.hasPrefix("-") { insertAt = index + 1 }
                }
                lines.insert("\(targetsIndent)  - \(testsName)", at: insertAt)
                return lines.joined(separator: "\n")
            } else {
                let targetListIndent = testIndent + "  "
                lines.insert(contentsOf: ["\(targetListIndent)targets:", "\(targetListIndent)  - \(testsName)"], at: testIndex + 1)
                return lines.joined(separator: "\n")
            }
        }
        let testIndent = baseIndent + "  "
        let targetsIndent = testIndent + "  "
        let newLines = ["\(baseIndent)test:", "\(testIndent)targets:", "\(targetsIndent)- \(testsName)"]
        lines.insert(contentsOf: newLines, at: end)
        return lines.joined(separator: "\n")
    }

    static func hasUnitTestTarget(inProjectYML yml: String) -> Bool {
        yml.range(of: #"(?m)^[ \t]*type:[ \t]*['\"]?bundle\.unit-test['\"]?[ \t]*$"#, options: .regularExpression) != nil
    }

    /// Returns `yml` with the `<AppName>Tests` target and the app target's
    /// scheme `testTargets` action added when missing. Idempotent: already
    /// configured YAML comes back byte-for-byte unchanged.
    static func addingTestTarget(toProjectYML yml: String, appName: String, bundleID: String, version: String, devicesFamily: String) -> String {
        let app = sanitizedAppName(appName)
        let testsName = testTargetName(for: app)
        var text = yml
        var changed = false

        // 1. Include the test target in the generated app scheme's Test action.
        let testTargetsRegex = #"(?m)^[ \t]*-[ \t]*\#(testsName)[ \t]*$"#
        let hasSchemeTestTarget = text.range(of: testTargetsRegex, options: .regularExpression) != nil
        if !hasSchemeTestTarget {
            let emptyScheme = #"(?m)^([ \t]*)scheme:[ \t]*\{\}[ \t]*$"#
            if let regex = try? NSRegularExpression(pattern: emptyScheme) {
                let ns = text as NSString
                if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let indent = ns.substring(with: match.range(at: 1))
                    let replacement = "\(indent)scheme:\n\(indent)  testTargets:\n\(indent)    - \(testsName)"
                    text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: NSRegularExpression.escapedTemplate(for: replacement))
                    changed = true
                }
            } else if let range = text.range(of: #"(?m)^([ \t]*)scheme:[ \t]*$"#, options: .regularExpression) {
                // A target scheme exists without an empty flow map; append
                // testTargets under it when it has no testTargets key yet.
                if text.range(of: #"(?m)^[ \t]*testTargets:"#, options: .regularExpression) == nil {
                    let line = text[range]
                    let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                    let replacement = "\(line)\n\(indent)  testTargets:\n\(indent)    - \(testsName)"
                    text.replaceSubrange(range, with: replacement)
                    changed = true
                }
            }
        }

        // 2. Add the bundle.unit-test target when it is not already present.
        let hasTargetName = text.components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == "\(testsName):" }
        if !hasUnitTestTarget(inProjectYML: text) || !hasTargetName {
            let block = testTargetBlock(appName: app, bundleID: bundleID, version: version, devicesFamily: devicesFamily)
            text = insertingTargetBlock(block, into: text)
            changed = true
        }

        // 3. For projects with explicit `schemes:` (common in pulled repos),
        // include the new test target in the app scheme's Test action too.
        if let updatedScheme = addingTestTargetToExplicitScheme(in: text, appName: app, testsName: testsName), updatedScheme != text {
            text = updatedScheme
            changed = true
        }
        return changed ? text : yml
    }

    /// Reads simple metadata from an existing project.yml for test target repair.
    static func projectName(inProjectYML yml: String) -> String? {
        firstMatch(in: yml, pattern: #"(?m)^name:\s*"?([^"\n]+?)"?\s*$"#)
    }

    static func bannerString(inProjectYML yml: String, key: String) -> String? {
        firstMatch(in: yml, pattern: #"(?m)\#(key):\s*"?([^"\n]+?)"?\s*$"#)
    }

    // MARK: - Detection

    /// True when the folder contains a unit-test target in project.yml or a
    /// non-empty `<AppName>Tests/` Swift source folder.
    static func hasTestTarget(in folder: URL, appName: String? = nil) -> Bool {
        let fm = FileManager.default
        let yml = (try? String(contentsOf: folder.appendingPathComponent("project.yml"), encoding: .utf8)) ?? ""
        if hasUnitTestTarget(inProjectYML: yml) { return true }
        let name = appName ?? projectName(inProjectYML: yml) ?? folder.lastPathComponent
        let testsName = testTargetName(for: name)
        let testsDir = folder.appendingPathComponent(testsName, isDirectory: true)
        if let enumerator = fm.enumerator(at: testsDir, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator where url.pathExtension.lowercased() == "swift" {
                return true
            }
        }
        return false
    }

    // MARK: - Path and source validation for AI-generated tests

    static func testPathValidationError(_ path: String, appName: String) -> String? {
        let raw = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "The model returned a test file with an empty path." }
        guard !raw.hasPrefix("/"), !raw.hasPrefix("~"), !raw.contains("\\") else {
            return "The model returned an unsafe test file path: \(raw)."
        }
        let prefix = testTargetName(for: appName) + "/"
        guard raw.hasPrefix(prefix), raw.hasSuffix(".swift") else {
            return "Test files must live in \(testTargetName(for: appName))/ and end in .swift: \(raw)."
        }
        let components = raw.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard components.count >= 2, components.count <= 5,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            return "The model returned an unsafe test file path: \(raw)."
        }
        return nil
    }

    static func isTestFilePath(_ path: String, appName: String) -> Bool {
        testPathValidationError(path, appName: appName) == nil
    }

    static func testSourceValidationError(_ contents: String, path: String) -> String? {
        guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "The model returned an empty test file: \(path)."
        }
        guard contents.range(of: #"@main\b"#, options: .regularExpression) == nil else {
            return "The model included a second @main entry point in test file \(path)."
        }
        return nil
    }

    // MARK: - xcodebuild test command

    static func testCommandArguments(project: URL, scheme: String, simulatorUDID: String) -> [String] {
        [
            "test",
            "-project", project.path,
            "-scheme", scheme,
            "-destination", "platform=iOS Simulator,id=\(simulatorUDID)",
            "CODE_SIGNING_ALLOWED=NO",
        ]
    }

    // MARK: - Result parsing

    /// Parses individual test results and falls back to Swift Testing / XCTest
    /// run totals when no individual lines are present.
    static func parseTestResults(from output: String) -> UnitTestRunSummary {
        var passed = 0
        var failed = 0
        var failures: [UnitTestFailure] = []
        var seen = Set<String>()

        func record(name rawName: String, didPass: Bool, message: String = "") {
            var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
            name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            guard seen.insert(name).inserted else { return }
            if didPass { passed += 1 } else {
                failed += 1
                failures.append(UnitTestFailure(name: name, message: message.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // XCTest classic output:
            // Test Case '-[MyAppTests.ModelTests testFoo]' passed (0.001 seconds).
            if line.hasPrefix("Test Case ") {
                if let passedRange = line.range(of: " passed ") {
                    let name = String(line[line.index(line.startIndex, offsetBy: "Test Case ".count)..<passedRange.lowerBound])
                    record(name: name, didPass: true)
                    continue
                }
                if let failedRange = line.range(of: " failed ") {
                    let name = String(line[line.index(line.startIndex, offsetBy: "Test Case ".count)..<failedRange.lowerBound])
                    let message = String(line[failedRange.upperBound...])
                    record(name: name, didPass: false, message: message)
                    continue
                }
            }

            // Swift Testing output:
            // ✔ Test "sanity()" passed after 0.001 seconds.
            // ✘ Test failureCase() failed after 0.002 seconds with 1 issue.
            // Lines such as ◇ Test ... started / ✘ Test ... recorded an issue
            // / ✔ Test run with 2 tests ... are not individual test results.
            let isPass = line.hasPrefix("✔ Test ")
            let isFail = line.hasPrefix("✘ Test ")
            guard isPass || isFail else { continue }
            let rest = String(line.dropFirst(isPass ? "✔ Test ".count : "✘ Test ".count))
            guard !rest.hasPrefix("run with "), !rest.hasPrefix("run ") else { continue }
            if let passedRange = rest.range(of: " passed") {
                let name = String(rest[..<passedRange.lowerBound])
                guard !name.localizedCaseInsensitiveContains("run with") else { continue }
                record(name: name, didPass: true)
                continue
            }
            if let failedRange = rest.range(of: " failed") {
                let name = String(rest[..<failedRange.lowerBound])
                guard !name.localizedCaseInsensitiveContains("run with") else { continue }
                let message = String(rest[failedRange.upperBound...])
                record(name: name, didPass: false, message: message)
                continue
            }
        }

        if passed + failed > 0 {
            return UnitTestRunSummary(total: passed + failed, passed: passed, failed: failed, failures: failures)
        }

        // Fallback 1: Swift Testing run summary, e.g.
        // ✔ Test run with 3 tests in 2 suites passed after 0.01 seconds.
        if let run = firstMatch(in: output, pattern: #"Test run with (\d+) tests?(?: in \d+ suites?)? (passed|failed)"#) {
            let total = Int(run) ?? 0
            let status = firstMatch(in: output, pattern: #"Test run with \d+ tests?(?: in \d+ suites?)? (passed|failed)"#) ?? ""
            let issues = Int(firstMatch(in: output, pattern: #"failed after [\d.]+ seconds? with (\d+) issues?"#) ?? "") ?? 0
            let failedCount = status == "failed" ? max(1, min(total, issues)) : 0
            return UnitTestRunSummary(total: total, passed: max(0, total - failedCount), failed: failedCount, failures: [])
        }

        // Fallback 2: XCTest run summary, e.g.
        // Executed 3 tests, with 1 failure (0 unexpected) in 0.01 seconds
        if let executed = Int(firstMatch(in: output, pattern: #"Executed (\d+) tests?, with (\d+) failures?"#) ?? "") {
            let failureCount = Int(firstMatch(in: output, pattern: #"Executed \d+ tests?, with (\d+) failures?"#) ?? "") ?? 0
            return UnitTestRunSummary(total: executed, passed: max(0, executed - failureCount), failed: failureCount, failures: [])
        }

        return UnitTestRunSummary(total: 0, passed: 0, failed: 0, failures: [])
    }

    /// Compact diagnostics for Fix with AI: failed test names/messages plus
    /// relevant error lines and a bounded tail of the test log.
    static func failureExcerpt(from log: String, maxCharacters: Int = 6000) -> String {
        let summary = parseTestResults(from: log)
        var picked: [String] = []
        if !summary.failures.isEmpty {
            picked.append("Failed tests: " + summary.failures.map { $0.name + ($0.message.isEmpty ? "" : " — " + $0.message) }.joined(separator: "; "))
        }
        let lines = log.components(separatedBy: .newlines)
        let interesting = lines.filter { line in
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let l = t.lowercased()
            return t.hasPrefix("✘") || t.hasPrefix("Test Case ") && l.contains("failed")
                || l.contains("error:") || l.contains("expectation failed")
                || l.contains("recorded an issue") || l.contains("testing failed")
                || l.contains("xcodebuild: error") || l.contains("** test failed **")
                || l.contains("failed after")
        }
        var unique: [String] = []
        for line in interesting where !unique.contains(line) { unique.append(line) }
        picked.append(contentsOf: unique.prefix(80))
        if picked.count < 6 {
            let tail = lines.suffix(60).map { $0 }
            picked.append(contentsOf: tail)
        }
        let joined = picked.joined(separator: "\n")
        return joined.count > maxCharacters ? String(joined.prefix(maxCharacters)) : joined
    }

    // MARK: - Private regex helpers

    private static func sanitizedAppName(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "App" : cleaned
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let value = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
