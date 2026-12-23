import Foundation
import AppKit
import ImageIO
import Vision

/// Remembers the latest AI `<plan>` for a project so optional Simulator UI
/// verification can check that the screens the agent planned are actually
/// visible in the running app.
enum AgentPlanStore {
    static let keyPrefix = "agent.uiplan."

    static func key(for folder: URL) -> String {
        keyPrefix + ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    static func save(_ plan: [String], folder: URL) {
        let cleaned = plan.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty, let data = try? JSONEncoder().encode(cleaned),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = SettingsDatabase.set(json, forKey: key(for: folder))
    }

    static func load(folder: URL) -> [String] {
        guard let raw = SettingsDatabase.string(forKey: key(for: folder)),
              let data = raw.data(using: .utf8),
              let plan = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return plan
    }

    static func clear(folder: URL) {
        SettingsDatabase.remove(forKey: key(for: folder))
    }
}

struct SimulatorUISnapshot: Equatable {
    let bundleID: String
    let numberedElements: [String]
    let text: String
    let screenshotURL: URL?
    let crashReport: String?

    var elementCount: Int { numberedElements.count }
    var hasCrashReport: Bool { crashReport != nil }
}

struct SimulatorUIVerificationReport: Equatable {
    let passed: Bool
    let summary: String
    let issues: [String]
    let rawResponse: String
    let snapshotText: String
    let screenshotURL: URL?

    var logText: String {
        var lines = [
            "AI UI verification: \(passed ? "PASS" : "FAIL")",
            "Summary: \(summary)"
        ]
        if !issues.isEmpty {
            lines.append("Issues:")
            lines.append(contentsOf: issues.map { "- \($0)" })
        }
        if let screenshotURL {
            lines.append("Snapshot screenshot: \(screenshotURL.path) (not uploaded to the AI)")
        }
        lines.append("")
        lines.append(snapshotText)
        return lines.joined(separator: "\n")
    }
}

/// Optional AI Simulator UI verification helper. It launches/activates the
/// installed app, captures a transient screenshot for local Vision OCR (the
/// image itself is not sent to the AI), converts visible text/controls into a
/// compact numbered snapshot, checks recent Simulator crash logs and returns a
/// small text snapshot for the AI verifier.
enum SimulatorUIVerification {
    static let maxSnapshotElements = 80
    static let maxElementCharacters = 140

    struct RecognizedElement: Equatable {
        let text: String
        let x: Double
        let y: Double
        let confidence: Float
    }

    /// Extracts visible text lines in reading order using Apple Vision OCR.
    static func recognizeText(in imageURL: URL) throws -> [RecognizedElement] {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw BuildError("Could not load the Simulator screenshot for UI verification.")
        }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        var results: [RecognizedElement] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let box = observation.boundingBox
            results.append(RecognizedElement(text: text, x: Double(box.minX), y: Double(box.midY), confidence: candidate.confidence))
        }
        return results.sorted { lhs, rhs in
            if abs(lhs.y - rhs.y) > 0.018 { return lhs.y > rhs.y }
            return lhs.x < rhs.x
        }
    }

    static func numbered(elements: [RecognizedElement]) -> [String] {
        let sorted = elements.sorted { lhs, rhs in
            if abs(lhs.y - rhs.y) > 0.018 { return lhs.y > rhs.y }
            return lhs.x < rhs.x
        }
        return sorted.prefix(maxSnapshotElements).enumerated().map { index, element in
            let text = element.text.count > maxElementCharacters ? String(element.text.prefix(maxElementCharacters)) + "…" : element.text
            let yPercent = Int(((1.0 - element.y) * 100).rounded())
            let xPercent = Int((element.x * 100).rounded())
            return "\(index + 1). [y≈\(yPercent)% x≈\(xPercent)%] \"\(text)\""
        }
    }

    static func formatSnapshot(bundleID: String, launchOutput: String, numberedElements: [String], totalElements: Int, screenshotName: String?, crashReport: String?) -> String {
        var lines: [String] = []
        lines.append("Simulator UI snapshot for \(bundleID)")
        lines.append("App launch: \(launchOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "launched" : launchOutput.trimmingCharacters(in: .whitespacesAndNewlines))")
        if let screenshotName {
            lines.append("Screenshot: \(screenshotName) (local only — not uploaded to the AI)")
        }
        lines.append("Visible text/control elements: \(totalElements)\(totalElements > numberedElements.count ? " (first \(numberedElements.count) shown)" : "")")
        if numberedElements.isEmpty {
            lines.append("(no text elements were recognized — the screen may be blank, image-only, or the app may not be rendering)")
        } else {
            lines.append(contentsOf: numberedElements)
        }
        if let crashReport, !crashReport.isEmpty {
            lines.append("")
            lines.append("Crash report detected:")
            lines.append(crashReport)
        }
        return lines.joined(separator: "\n")
    }

    /// Looks for a recent crash log for the app in Simulator or host diagnostic
    /// report folders. Returns a short filename/excerpt when found.
    static func recentCrashReport(udid: String, appName: String, since: Date) -> String? {
        let cleanName = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !udid.isEmpty else { return nil }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let folders = [
            home.appendingPathComponent("Library/Developer/CoreSimulator/Devices/\(udid)/data/Library/Logs/CrashReporter", isDirectory: true),
            home.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        ]
        var candidates: [(url: URL, date: Date)] = []
        for folder in folders {
            guard let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                guard ["ips", "crash"].contains(ext) else { continue }
                let name = url.lastPathComponent.lowercased()
                guard name.contains(cleanName.lowercased()) else { continue }
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true, let date = values.contentModificationDate,
                      date >= since.addingTimeInterval(-4) else { continue }
                candidates.append((url, date))
            }
        }
        guard let newest = candidates.sorted(by: { $0.date > $1.date }).first else { return nil }
        let excerpt = (try? String(contentsOf: newest.url, encoding: .utf8))?.prefix(1200) ?? ""
        return "\(newest.url.lastPathComponent)\n\(excerpt)"
    }

    /// Launches the app, waits briefly for the first screen, takes a local
    /// screenshot for OCR and builds the compact numbered snapshot. The
    /// screenshot is kept in the run's output folder for reference but only the
    /// compact text snapshot is sent to the AI verifier.
    static func captureSnapshot(udid: String, bundleID: String, appName: String, outputFolder: URL, waitSeconds: TimeInterval = 1.6) throws -> SimulatorUISnapshot {
        let started = Date()
        let launchOutput = try SimulatorQuickActions.launchApp(udid: udid, bundleID: bundleID)
        if waitSeconds > 0 {
            Thread.sleep(forTimeInterval: waitSeconds)
        }
        let screenshot = try SimulatorQuickActions.captureScreenshotFile(udid: udid, outputDirectory: outputFolder)
        let elements = try recognizeText(in: screenshot)
        let numberedElements = numbered(elements: elements)
        let crash = recentCrashReport(udid: udid, appName: appName, since: started)
        let text = formatSnapshot(
            bundleID: bundleID,
            launchOutput: launchOutput,
            numberedElements: numberedElements,
            totalElements: elements.count,
            screenshotName: screenshot.lastPathComponent,
            crashReport: crash
        )
        return SimulatorUISnapshot(
            bundleID: bundleID,
            numberedElements: numberedElements,
            text: text,
            screenshotURL: screenshot,
            crashReport: crash
        )
    }

    /// Parses the verifier's small text response into pass/fail, summary and
    /// issue bullets. Never throws: unparseable responses become a conservative
    /// failure with the raw response stored for inspection.
    static func parseReport(_ raw: String, snapshotText: String, screenshotURL: URL?) -> SimulatorUIVerificationReport {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var passed: Bool?
        var summary = ""
        var issues: [String] = []
        var inIssues = false
        for line in lines {
            let upper = line.uppercased()
            if upper.hasPrefix("VERDICT:") || upper.hasPrefix("VERDICT :") {
                let value = upper.dropFirst(7).trimmingCharacters(in: .whitespaces)
                if value.contains("PASS") && !value.contains("FAIL") { passed = true }
                else if value.contains("FAIL") { passed = false }
                inIssues = false
            } else if upper.hasPrefix("SUMMARY:") || upper.hasPrefix("SUMMARY :") {
                summary = line.dropFirst(8).trimmingCharacters(in: .whitespaces)
                inIssues = false
            } else if upper.hasPrefix("ISSUES:") || upper.hasPrefix("ISSUES :") || line.lowercased() == "issues" {
                inIssues = true
                let rest = line.contains(":") ? line.drop(while: { $0 != ":" }).dropFirst().trimmingCharacters(in: .whitespaces) : ""
                if !rest.isEmpty { issues.append(rest) }
            } else if inIssues {
                let cleaned = line.trimmingCharacters(in: CharacterSet(charactersIn: "-*• \t"))
                if !cleaned.isEmpty, cleaned.lowercased() != "none" { issues.append(cleaned) }
            }
        }
        if passed == nil {
            let lower = trimmed.lowercased()
            if lower.contains("verdict: pass") || lower.contains("\"passed\": true") { passed = true }
            else if lower.contains("verdict: fail") || lower.contains("\"passed\": false") { passed = false }
            else { passed = false }
        }
        if summary.isEmpty {
            let fallbackLine = lines.first(where: { !$0.uppercased().hasPrefix("VERDICT") && !$0.uppercased().hasPrefix("ISSUES") }) ?? ""
            summary = fallbackLine.isEmpty ? (passed == true ? "UI verification passed." : "UI verification returned an unparseable response; see details.") : fallbackLine
        }
        if issues.isEmpty, passed == false, !trimmed.isEmpty {
            // Keep a compact excerpt so a FAIL without bullets is still explainable.
            let excerpt = trimmed.count > 800 ? String(trimmed.prefix(800)) + "…" : trimmed
            issues.append(excerpt)
        }
        return SimulatorUIVerificationReport(
            passed: passed ?? false,
            summary: summary,
            issues: issues,
            rawResponse: trimmed,
            snapshotText: snapshotText,
            screenshotURL: screenshotURL
        )
    }
}
